-- Who asked for the app, before they get it.
--
-- Run after handoff.sql. Safe to run twice.
--
-- Until now anybody could take the APK off the website and nobody knew. This
-- puts a form in front of it: a name, a university, a department, a semester
-- and an email. In return the form issues a one-time token, and the only way
-- to the file is an Edge Function that will not hand out a download link
-- without one.
--
-- Three things this is honestly not:
--
--   * It is not airtight. One student who downloads the APK can send the file
--     to forty people over WhatsApp, and this will never know. It stops
--     somebody taking the app without saying who they are; it cannot stop
--     somebody being given it.
--   * It is not anonymous, and that is the point of it. This table holds real
--     names and real email addresses of real people, which is more than Lecto
--     has ever asked anybody for. The privacy page says so now, in those
--     words, and the form says so above the button.
--   * It is not a sign-in. Nothing here becomes an account, nothing is
--     checked against the app, and a person who fills it in twice is simply
--     two rows.

begin;

create table if not exists public.download_requests (
  id          uuid primary key default gen_random_uuid(),

  full_name   text not null,
  university  text not null,
  department  text not null,
  semester    text,
  email       text not null,

  -- The one-time ticket to the file. Random, not derived from anything about
  -- the person, so the token says nothing if it leaks on its own.
  -- pgcrypto lives in the `extensions` schema on Supabase, not in public, so
  -- every function below that reaches for gen_random_bytes has to say so in
  -- its search_path. Getting this wrong fails only on the happy path -- the
  -- validation branches return before they ever generate a token -- which is
  -- exactly the kind of bug that reaches a student rather than a test.
  token       text not null unique default encode(gen_random_bytes(24), 'hex'),
  claimed_at  timestamptz,
  claims      int not null default 0,

  -- What the site knew without asking: which page they came from, and what
  -- version was on offer at the time. Nothing that identifies a device.
  came_from   text,
  app_version text,

  created_at  timestamptz not null default now()
);

create index if not exists idx_download_requests_created
  on public.download_requests (created_at desc);
create index if not exists idx_download_requests_email
  on public.download_requests (lower(email));

alter table public.download_requests enable row level security;

-- No policies. Everything goes through the functions below, so there is no
-- query shape that hands somebody else's name and email to a stranger.

-- ---------------------------------------------------------------------------
-- Asking
-- ---------------------------------------------------------------------------
--
-- Answers an unauthenticated caller, because the person filling this in has
-- not got the app yet and there is nothing for them to sign in to.
--
-- It returns the token and nothing else. Not the row, not an id that could be
-- counted up, and above all not anybody else's answers.
create or replace function public.request_download(
  p_name       text,
  p_university text,
  p_department text,
  p_email      text,
  p_semester   text default null,
  p_came_from  text default null,
  p_version    text default null
)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $fn$
declare
  name_  text := nullif(btrim(coalesce(p_name, '')), '');
  uni    text := nullif(btrim(coalesce(p_university, '')), '');
  dept   text := nullif(btrim(coalesce(p_department, '')), '');
  mail   text := lower(nullif(btrim(coalesce(p_email, '')), ''));
  fresh  text;
begin
  if name_ is null or uni is null or dept is null or mail is null then
    return jsonb_build_object('ok', false, 'why', 'missing');
  end if;
  if length(name_) > 120 or length(uni) > 160 or length(dept) > 160
     or length(mail) > 160 then
    return jsonb_build_object('ok', false, 'why', 'too_long');
  end if;
  -- Deliberately loose. A regular expression that insists on what an email
  -- "really" looks like turns away real addresses, and a wrong one here costs
  -- nothing: the download is not sent by email.
  if mail !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    return jsonb_build_object('ok', false, 'why', 'email');
  end if;

  -- Somebody downloading again on a new phone is not a new person. Reusing
  -- their row keeps the list a list of people rather than of button presses,
  -- and hands them a fresh token either way.
  update public.download_requests
     set full_name   = name_,
         university  = uni,
         department  = dept,
         semester    = coalesce(nullif(btrim(coalesce(p_semester, '')), ''), semester),
         token       = encode(gen_random_bytes(24), 'hex'),
         -- claimed_at is deliberately left alone. The new token kills the old
         -- one, which is the part that matters; whether this person has ever
         -- actually had the app is a different fact and worth keeping.
         came_from   = coalesce(p_came_from, came_from),
         app_version = coalesce(p_version, app_version)
   where lower(email) = mail
  returning token into fresh;

  if fresh is null then
    insert into public.download_requests
      (full_name, university, department, semester, email, came_from, app_version)
    values (name_, uni, dept,
            nullif(btrim(coalesce(p_semester, '')), ''), mail,
            p_came_from, p_version)
    returning token into fresh;
  end if;

  return jsonb_build_object('ok', true, 'token', fresh);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Spending the token
-- ---------------------------------------------------------------------------
--
-- Called only by the Edge Function, with the service role, which is why there
-- is no grant for anon below. Returns whether the token is good and records
-- that it was used, so the admin can see who got as far as the file and who
-- filled the form in and walked away.
--
-- A token stays usable rather than dying on first use: a download that fails
-- halfway, on the signal a lecture theatre has, must not cost somebody their
-- only chance at the app. `claims` counts the attempts instead, which is the
-- interesting number anyway.
create or replace function public.claim_download(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $fn$
declare
  row public.download_requests%rowtype;
begin
  if p_token is null or length(p_token) <> 48 then
    return jsonb_build_object('ok', false);
  end if;

  update public.download_requests
     set claimed_at = coalesce(claimed_at, now()),
         claims = claims + 1
   where token = p_token
  returning * into row;

  if not found then
    return jsonb_build_object('ok', false);
  end if;
  return jsonb_build_object('ok', true, 'who', row.full_name);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- What the admin sees
-- ---------------------------------------------------------------------------

create or replace function public.admin_downloads(p_query text default null)
returns jsonb language plpgsql security definer stable
set search_path = public, extensions as $fn$
declare
  q text := nullif(btrim(coalesce(p_query, '')), '');
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  return jsonb_build_object(
    'totals', jsonb_build_object(
      'asked',      (select count(*) from public.download_requests),
      'downloaded', (select count(*) from public.download_requests
                     where claimed_at is not null),
      'today',      (select count(*) from public.download_requests
                     where created_at >= current_date),
      'week',       (select count(*) from public.download_requests
                     where created_at >= now() - interval '7 days'),
      'universities', (select count(distinct lower(university))
                       from public.download_requests)
    ),
    -- Where it is spreading, which is the question a list of names does not
    -- answer on its own.
    'places', coalesce((
      select jsonb_agg(x order by (x->>'n')::int desc)
      from (
        select jsonb_build_object(
                 'university', university,
                 'department', department,
                 'n', count(*)
               ) as x
        from public.download_requests
        group by university, department
        order by count(*) desc
        limit 25
      ) t
    ), '[]'::jsonb),
    'people', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',         d.id,
                 'name',       d.full_name,
                 'university', d.university,
                 'department', d.department,
                 'semester',   d.semester,
                 'email',      d.email,
                 'got_it',     d.claimed_at is not null,
                 'claims',     d.claims,
                 'version',    d.app_version,
                 'at',         d.created_at
               ) order by d.created_at desc
             )
      from (
        select * from public.download_requests
        where q is null
           or full_name ilike '%' || q || '%'
           or email ilike '%' || q || '%'
           or university ilike '%' || q || '%'
           or department ilike '%' || q || '%'
        order by created_at desc
        limit 300
      ) d
    ), '[]'::jsonb)
  );
end;
$fn$;

-- Removing somebody who asks to be removed, which they are entitled to do.
create or replace function public.forget_download(p_id uuid)
returns void language plpgsql security definer
set search_path = public, extensions as $fn$
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;
  delete from public.download_requests where id = p_id;
end;
$fn$;

revoke all on function public.request_download(text, text, text, text, text, text, text) from public;
revoke all on function public.claim_download(text) from public;
revoke all on function public.admin_downloads(text) from public;
revoke all on function public.forget_download(uuid) from public;

-- The form is filled in by somebody with no account, so anon may ask.
grant execute on function public.request_download(text, text, text, text, text, text, text)
  to anon, authenticated;
-- claim_download is for the Edge Function and its service role only. No grant.
grant execute on function public.admin_downloads(text) to authenticated;
grant execute on function public.forget_download(uuid) to authenticated;

commit;
