-- What arrives on a student's phone, and the push that tells them.
-- Run after admin_api.sql. Safe to run twice.
--
-- The whole point of the class is that nobody has to go and look. A student
-- opens Lecto and their tasks, quizzes, timetable and lecture notes are
-- already there. This is the call that does it.

begin;

-- The one-argument version from before paging. Postgres keeps both as
-- separate functions, and then a call with only p_since cannot be resolved:
--
--   PGRST203: Could not choose the best candidate function
--
-- Which is not a theoretical problem. Every copy of the app already on a
-- phone sends one argument, so leaving the old one here breaks exactly the
-- people who have not updated yet. Dropping it lets their call fall through
-- to the new function's default.
drop function if exists public.my_feed(timestamptz);

-- ---------------------------------------------------------------------------
-- Corrections and removals
-- ---------------------------------------------------------------------------
--
-- The feed used to send a lecture once, when it was first shared. A recorder
-- fixing a bad paste, or taking a lecture back, never reached a phone that
-- already had it; nor did a CR deleting an announcement. Phones from 1.3.3
-- ask for both (p_version 2). Older phones are sent exactly what they always
-- were: they replace a lecture's notes wholesale when it arrives again, and a
-- correction would wipe the ticks and notes a student had added.

-- When a lecture's title or notes last changed. Set here, never by a phone.
alter table public.lecture_posts
  add column if not exists edited_at timestamptz;

create index if not exists idx_lecture_posts_edited
  on public.lecture_posts (edited_at) where edited_at is not null;

create or replace function public.lecture_posts_touched()
returns trigger language plpgsql as $fn$
begin
  -- Runs after lecture_posts_no_transcript (triggers go in name order), so a
  -- transcript being cut off counts as a change and a re-save that changes
  -- nothing does not.
  if new.notes_markdown is distinct from old.notes_markdown
     or new.title is distinct from old.title then
    new.edited_at := now();
  else
    new.edited_at := old.edited_at;
  end if;
  return new;
end;
$fn$;

drop trigger if exists lecture_posts_touched on public.lecture_posts;
create trigger lecture_posts_touched
  before update on public.lecture_posts
  for each row execute function public.lecture_posts_touched();

-- An announcement's edit time came from the CR's phone. A phone clock running
-- behind put the edit before everybody's mark, so it never arrived; one
-- running ahead sent it again on every sync. The server's clock decides.
create or replace function public.class_posts_touched()
returns trigger language plpgsql as $fn$
begin
  if (new.kind, new.title, new.body, new.due_at, new.urgent)
       is distinct from (old.kind, old.title, old.body, old.due_at, old.urgent)
     or new.edited_at is distinct from old.edited_at then
    new.edited_at := now();
  end if;
  return new;
end;
$fn$;

drop trigger if exists class_posts_touched on public.class_posts;
create trigger class_posts_touched
  before update on public.class_posts
  for each row execute function public.class_posts_touched();

-- What a phone does not get to decide about a shared lecture: whose it is,
-- whose name is on it, which subject and day it belongs to, how many thanks
-- it has, or when it was shared. A borrowed name would let anybody post as
-- the CR, and a lecture dated last month would land behind every phone's
-- mark and never arrive. The database's own writes (the thanks count,
-- deleting an account) and the SQL editor are not phones, and pass.
-- The name the caller goes by in their class. Only ever their own.
create or replace function public.my_class_name()
returns text language sql security definer stable
set search_path = public as $fn$
  select nullif(trim(display_name), '') from public.profiles
  where user_id = auth.uid();
$fn$;

revoke all on function public.my_class_name() from public, anon;
grant execute on function public.my_class_name() to authenticated;

create or replace function public.lecture_posts_guard()
returns trigger language plpgsql
set search_path = public as $fn$
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    -- author_id is the caller's own: the insert policy refuses anything else.
    new.author_name := coalesce(public.my_class_name(), new.author_name);
    new.thanks     := 0;
    new.created_at := now();
    new.edited_at  := null;
  else
    new.author_id    := old.author_id;
    new.author_name  := old.author_name;
    new.subject_id   := old.subject_id;
    new.lecture_date := old.lecture_date;
    new.sitting      := old.sitting;
    new.thanks       := old.thanks;
    new.created_at   := old.created_at;
  end if;
  return new;
end;
$fn$;

drop trigger if exists lecture_posts_guard on public.lecture_posts;
create trigger lecture_posts_guard
  before insert or update on public.lecture_posts
  for each row execute function public.lecture_posts_guard();

-- What was taken back or deleted, so phones can take it off too. Only ids:
-- nothing that was in it is kept.
create table if not exists public.feed_gone (
  id         uuid primary key,
  subject_id uuid not null,
  gone_at    timestamptz not null default now()
);

create index if not exists idx_feed_gone_at on public.feed_gone (gone_at);

-- Read only by my_feed, which runs as its owner. Nobody else sees it.
alter table public.feed_gone enable row level security;
revoke all on public.feed_gone from anon, authenticated;

create or replace function public.feed_note_gone()
returns trigger language plpgsql security definer
set search_path = public as $fn$
begin
  -- A whole subject or class being deleted takes its posts with it; phones
  -- see the subject itself go, so there is nothing to note.
  if exists (select 1 from public.class_subjects where id = old.subject_id) then
    insert into public.feed_gone (id, subject_id)
    values (old.id, old.subject_id)
    on conflict (id) do update set gone_at = excluded.gone_at;
  end if;
  -- A year is longer than any phone goes without opening Lecto in a term.
  delete from public.feed_gone where gone_at < now() - interval '1 year';
  return old;
end;
$fn$;

drop trigger if exists lecture_posts_gone on public.lecture_posts;
create trigger lecture_posts_gone
  after delete on public.lecture_posts
  for each row execute function public.feed_note_gone();

drop trigger if exists class_posts_gone on public.class_posts;
create trigger class_posts_gone
  after delete on public.class_posts
  for each row execute function public.feed_note_gone();

-- ---------------------------------------------------------------------------
-- The feed
-- ---------------------------------------------------------------------------
--
-- Returns a page at a time rather than everything.
--
-- A term is roughly a hundred and fifty lectures, and a lecture's notes are
-- fifteen kilobytes, so "everything since null" is a two-megabyte reply — to
-- a phone on one bar in a lecture theatre. It would time out, retry, and time
-- out again, and the student would see an app that never fills in.
--
-- So: oldest first, capped, and `through` says where the next page starts.
-- `more` tells the phone to come straight back for it.
--
-- Where `through` is put matters more than anything else here, because
-- whatever is before it is never sent again:
--   * a list that came back full stops it at its own last row, not at the
--     newest thing in any list — a recent announcement used to carry the
--     mark past forty lectures that had not been sent yet;
--   * one microsecond before that row, because things saved together share
--     a time, and the ones that did not fit would otherwise be stepped over;
--   * never later than ten seconds ago. A lecture is stamped when its save
--     starts and seen when it finishes; one still saving while the page was
--     read would otherwise land behind the mark and never arrive.
-- Phones from 1.3.3 take things sent twice in their stride. Older ones get
-- the mark they always got.
drop function if exists public.my_feed(timestamptz, int);

create or replace function public.my_feed(
  p_since   timestamptz default null,
  p_limit   int default 40,
  p_version int default 1
)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  n     int := least(greatest(coalesce(p_limit, 40), 5), 100);
  fresh boolean := coalesce(p_version, 1) >= 2;
begin
  return (
    with mine as (
      select e.subject_id, s.name as subject_name, s.color
      from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      where e.user_id = auth.uid() and e.status = 'approved'
    ),
    lectures as (
      select * from (
        select lp.*, m.subject_name, m.color,
               case when fresh
                    then greatest(lp.created_at, coalesce(lp.edited_at, lp.created_at))
                    else lp.created_at end as touched
        from public.lecture_posts lp
        join mine m on m.subject_id = lp.subject_id
      ) x
      where p_since is null or x.touched > p_since
      order by x.touched, x.id
      limit n
    ),
    posts as (
      select * from (
        select cp.*, m.subject_name,
               greatest(cp.created_at, coalesce(cp.edited_at, cp.created_at)) as touched
        from public.class_posts cp
        join mine m on m.subject_id = cp.subject_id
      ) x
      where p_since is null or x.touched > p_since
      order by x.touched, x.id
      limit n * 3
    ),
    gone as (
      select g.id, g.gone_at
      from public.feed_gone g
      join mine m on m.subject_id = g.subject_id
      where fresh and (p_since is null or g.gone_at > p_since)
      order by g.gone_at, g.id
      limit 500
    ),
    edge as (
      select
        (select count(*) from lectures) >= n     as l_full,
        (select max(touched) from lectures)      as l_last,
        (select count(*) from posts)    >= n * 3 as p_full,
        (select max(touched) from posts)         as p_last,
        (select count(*) from gone)     >= 500   as g_full,
        (select max(gone_at) from gone)          as g_last
    )
    select jsonb_build_object(
      'v', 2,

      'lectures', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',           l.id,
                   'subject_id',   l.subject_id,
                   'subject',      l.subject_name,
                   'color',        l.color,
                   'lecture_date', l.lecture_date,
                   'title',        l.title,
                   'author',       l.author_name,
                   'author_is_me', l.author_id = auth.uid(),
                   'notes',        l.notes_markdown,
                   'minutes',      l.minutes,
                   'thanks',       l.thanks,
                   'created_at',   l.created_at,
                   'edited_at',    l.edited_at
                 ) order by l.touched, l.id
               )
        from lectures l
      ), '[]'::jsonb),

      'posts', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',         p.id,
                   'subject_id', p.subject_id,
                   'subject',    p.subject_name,
                   'kind',       p.kind,
                   'title',      p.title,
                   'body',       p.body,
                   'due_at',     p.due_at,
                   'author',     p.author_name,
                   'urgent',     p.urgent,
                   'created_at', p.created_at,
                   'edited_at',  p.edited_at
                 ) order by p.touched, p.id
               )
        from posts p
      ), '[]'::jsonb),

      'gone', coalesce((
        select jsonb_agg(jsonb_build_object('id', g.id) order by g.gone_at, g.id)
        from gone g
      ), '[]'::jsonb),

      'through', (
        select case
          when fresh then greatest(p_since, least(
            now() - interval '10 seconds',
            case when e.l_full then e.l_last - interval '1 microsecond' end,
            case when e.p_full then e.p_last - interval '1 microsecond' end,
            case when e.g_full then e.g_last - interval '1 microsecond' end))
          when e.l_full or e.p_full then least(
            case when e.l_full then e.l_last end,
            case when e.p_full then e.p_last end)
          else greatest(p_since, e.l_last, e.p_last)
        end
        from edge e
      ),
      'more', (select e.l_full or e.p_full or e.g_full from edge e),
      'now', now()
    )
  );
end;
$fn$;

revoke all on function public.my_feed(timestamptz, int, int) from public;
grant execute on function public.my_feed(timestamptz, int, int) to authenticated;

-- The feed filters on when something was written, across every subject a
-- student takes. The per-subject indexes do not help that.
create index if not exists idx_lecture_posts_created
  on public.lecture_posts (created_at);
create index if not exists idx_class_posts_created
  on public.class_posts (created_at);
create index if not exists idx_class_posts_edited
  on public.class_posts (edited_at) where edited_at is not null;

-- Every policy asks "is this person approved for this subject", which reads
-- by user first.
create index if not exists idx_enrollments_user_status
  on public.enrollments (user_id, status);

-- A CR's class manager reads every subject of one class.
create index if not exists idx_class_subjects_class
  on public.class_subjects (class_id);

-- ---------------------------------------------------------------------------
-- Registering a phone
-- ---------------------------------------------------------------------------
--
-- device_tokens is the one table that survived the rewrite, because it holds
-- nothing worth dropping and `create table if not exists` left it alone. That
-- is exactly the problem: it kept the old shape, including a NOT NULL
-- section_id for sections that no longer exist, so every registration failed
-- with 23502 even after the policy was fixed.
--
-- A phone is reachable by the person holding it now, not by a class: somebody
-- taking subjects in two sections has one phone, and would otherwise have
-- been registered twice and pushed twice for one announcement.
alter table public.device_tokens drop column if exists section_id;
--
-- `device_tokens` has no select policy on purpose: who is in the class and
-- how to reach them is not something a member needs to read. But an upsert
-- has to look for the row it might be replacing, so every registration was
-- refused:
--
--   42501: new row violates row-level security policy for "device_tokens"
--
-- which meant no phone was ever registered and no push could ever arrive.
-- A function with its own rights does the upsert instead, so the table stays
-- unreadable and a phone can still say where it is.
create or replace function public.register_push_token(p_token text)
returns void language plpgsql security definer
set search_path = public as $fn$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  if coalesce(trim(p_token), '') = '' then
    return;
  end if;

  -- One row per phone. Reinstalling must not leave a dead token behind
  -- collecting failures forever, and a phone that changes hands must not
  -- keep receiving the old owner's class.
  insert into public.device_tokens (token, user_id, updated_at)
  values (trim(p_token), auth.uid(), now())
  on conflict (token) do update
    set user_id = excluded.user_id, updated_at = now();
end;
$fn$;

revoke all on function public.register_push_token(text) from public;
grant execute on function public.register_push_token(text) to authenticated;

-- Letting go of a phone, for somebody leaving every class they were in.
create or replace function public.forget_push_token(p_token text)
returns void language sql security definer
set search_path = public as $fn$
  delete from public.device_tokens
  where token = p_token and user_id = auth.uid();
$fn$;

revoke all on function public.forget_push_token(text) from public;
grant execute on function public.forget_push_token(text) to authenticated;

-- ---------------------------------------------------------------------------
-- The push
-- ---------------------------------------------------------------------------
--
-- Only an announcement the CR marked urgent. Pushing everything would train
-- the class to mute Lecto, and then the one message that mattered is the one
-- nobody sees -- which is the WhatsApp problem this app exists to fix.

create or replace function public.notify_posted()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $fn$
declare
  fn_url  text;
  secret  text;
  subject text;
begin
  if not new.urgent then
    return new;
  end if;

  -- The push is extra. Nothing about it may stop the announcement itself:
  -- a project where push_config.sql was never run has no such table, and
  -- without this the CR's urgent post was refused outright.
  begin
    select value into fn_url from public.push_config where key = 'function_url';
    select value into secret from public.push_config where key = 'secret';
  exception when undefined_table then
    return new;
  end;
  if fn_url is null or secret is null then
    return new;   -- push not configured; it still lands in their tasks
  end if;

  select s.name into subject
  from public.class_subjects s where s.id = new.subject_id;

  begin
  perform net.http_post(
    url := fn_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-lecto-secret', secret
    ),
    body := jsonb_build_object(
      'subject_id', new.subject_id,
      -- The readable label, not the stored value: "cancelled from Sana" is
      -- what the column says and not what a person would write.
      'title', case new.kind
                 when 'assignment' then 'Assignment'
                 when 'quiz'       then 'Quiz'
                 when 'slides'     then 'Slides'
                 when 'cancelled'  then 'Class cancelled'
                 else 'Announcement'
               end || ' · ' || coalesce(subject, new.author_name),
      'body', new.title
    )
  );
  exception when others then
    raise warning 'notify_posted: no push for this post (%)', sqlerrm;
  end;
  return new;
end;
$fn$;

drop trigger if exists class_posts_notify on public.class_posts;
create trigger class_posts_notify
  after insert on public.class_posts
  for each row execute function public.notify_posted();

create extension if not exists pg_net with schema extensions;

commit;

-- ---------------------------------------------------------------------------
-- Point the trigger at the push function
-- ---------------------------------------------------------------------------
-- See push_config.sql.
