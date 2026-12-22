-- Handing your own notes from your phone to a laptop.
--
-- Run after study_site.sql. Safe to run twice.
--
-- The study site shows what the class shares. This is the other half: the
-- notes on your own phone, on the laptop in front of you, without emailing
-- yourself a file.
--
-- The important thing about this table is what it cannot do. Every row is a
-- blob that was encrypted on a phone with a key made from eight characters
-- that never left the two devices. Supabase cannot read it. The admin cannot
-- read it. Somebody who takes a copy of the whole database cannot read it;
-- they get a few hundred kilobytes of noise and a PBKDF2 cost of two hundred
-- thousand rounds per guess against a row that deleted itself half an hour
-- after it was written.
--
-- So this is not storage and it is not a backup. It is a drop box with a
-- half-life, and losing everything in it costs nothing, because the only copy
-- that matters is still on the phone.

begin;

create table if not exists public.handoffs (
  -- sha256("lecto-handoff-v1:" + code), first 32 hex characters. Derived from
  -- the code rather than chosen by the phone, because the laptop has to work
  -- out where to look knowing only what somebody typed.
  id         text primary key,
  payload    jsonb not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);

create index if not exists idx_handoffs_expires
  on public.handoffs (expires_at);

alter table public.handoffs enable row level security;

-- No policies at all, deliberately. Everything goes through the two functions
-- below, which means there is no shape of query that returns somebody else's
-- row by accident.

-- ---------------------------------------------------------------------------
-- Putting one there
-- ---------------------------------------------------------------------------
--
-- Signed in, because only the app does this and the app has an anonymous
-- identity already. It is not tied to a user on purpose: the row says nothing
-- about whose notes these are, so the table cannot be used to work out who
-- studies what.
create or replace function public.put_handoff(
  p_id      text,
  p_payload jsonb,
  p_minutes int default 30
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  minutes int := least(greatest(coalesce(p_minutes, 30), 5), 120);
  gone    int;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  if p_id is null or length(p_id) <> 32 then
    raise exception 'that is not a hand-off id';
  end if;
  -- Eight megabytes is far more than a term of notes and far less than a
  -- useful free file host.
  if pg_column_size(p_payload) > 8 * 1024 * 1024 then
    raise exception 'that bundle is too big';
  end if;

  -- Tidy up on the way past, so nothing has to be scheduled and the table
  -- never grows. Expired rows are unreadable anyway; this is housekeeping.
  delete from public.handoffs where expires_at < now();
  get diagnostics gone = row_count;

  insert into public.handoffs (id, payload, created_at, expires_at)
  values (p_id, p_payload, now(), now() + (minutes || ' minutes')::interval)
  on conflict (id) do update
    set payload = excluded.payload,
        created_at = now(),
        expires_at = excluded.expires_at;

  return jsonb_build_object('ok', true, 'minutes', minutes, 'swept', gone);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Taking it
-- ---------------------------------------------------------------------------
--
-- Answers an unauthenticated caller, like class_board, and for the same
-- reason: the study site has no sign-in, and what comes back is useless
-- without the code.
--
-- It does not delete on read. A laptop that reloads the page, or a student
-- who closes the tab and comes back, should not find their notes gone -- and
-- deleting early buys nothing, since anybody who could ask for the row again
-- could have kept the first answer.
create or replace function public.take_handoff(p_id text)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  row public.handoffs%rowtype;
begin
  if p_id is null or length(p_id) <> 32 then
    return jsonb_build_object('ok', false, 'why', 'unknown');
  end if;

  select * into row from public.handoffs
   where id = p_id and expires_at > now();

  if not found then
    -- One answer for "never existed", "already expired" and "wrong code", so
    -- the reply says nothing about which codes are real.
    return jsonb_build_object('ok', false, 'why', 'unknown');
  end if;

  return jsonb_build_object(
    'ok', true,
    'payload', row.payload,
    'expires_at', row.expires_at
  );
end;
$fn$;

-- A way to take it back, for somebody who changes their mind about having
-- put it there. Not required for anything to work.
create or replace function public.drop_handoff(p_id text)
returns void language plpgsql security definer
set search_path = public as $fn$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  delete from public.handoffs where id = p_id;
end;
$fn$;

revoke all on function public.put_handoff(text, jsonb, int) from public;
revoke all on function public.take_handoff(text) from public;
revoke all on function public.drop_handoff(text) from public;

grant execute on function public.put_handoff(text, jsonb, int) to authenticated;
grant execute on function public.take_handoff(text) to anon, authenticated;
grant execute on function public.drop_handoff(text) to authenticated;

commit;
