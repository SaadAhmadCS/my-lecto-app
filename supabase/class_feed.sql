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
-- So: oldest first, capped, and the caller remembers the timestamp of the
-- last row it actually received. `more` tells it to come straight back for
-- the next page. Across two or three launches a new student catches up, and
-- no single request is ever large.
create or replace function public.my_feed(
  p_since timestamptz default null,
  p_limit int default 40
)
returns jsonb language sql security definer stable
set search_path = public as $fn$
  with mine as (
    select e.subject_id, s.name as subject_name, s.color, c.name as class_name
    from public.enrollments e
    join public.class_subjects s on s.id = e.subject_id
    join public.classes c on c.id = s.class_id
    where e.user_id = auth.uid() and e.status = 'approved'
  ),
  lectures as (
    select lp.*, m.subject_name, m.color
    from public.lecture_posts lp
    join mine m on m.subject_id = lp.subject_id
    where p_since is null or lp.created_at > p_since
    order by lp.created_at
    limit least(greatest(coalesce(p_limit, 40), 5), 100)
  ),
  posts as (
    select cp.*, m.subject_name
    from public.class_posts cp
    join mine m on m.subject_id = cp.subject_id
    where p_since is null
       or cp.created_at > p_since
       -- An edited post has to come through again, or a corrected deadline
       -- never reaches the phone that already has the wrong one.
       or cp.edited_at > p_since
    order by cp.created_at
    limit least(greatest(coalesce(p_limit, 40), 5), 100) * 3
  )
  select jsonb_build_object(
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
                 'created_at',   l.created_at
               ) order by l.created_at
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
               ) order by p.created_at
             )
      from posts p
    ), '[]'::jsonb),

    -- The newest thing in this page. The caller stores it and asks again
    -- from there, so nothing is skipped and nothing is fetched twice.
    'through', greatest(
      coalesce((select max(created_at) from lectures), p_since),
      coalesce((select max(greatest(created_at, coalesce(edited_at,
                 created_at))) from posts), p_since)
    ),
    'more', (select count(*) from lectures)
            >= least(greatest(coalesce(p_limit, 40), 5), 100),
    'now', now()
  );
$fn$;

revoke all on function public.my_feed(timestamptz, int) from public;
grant execute on function public.my_feed(timestamptz, int) to authenticated;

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

  select value into fn_url from public.push_config where key = 'function_url';
  select value into secret from public.push_config where key = 'secret';
  if fn_url is null or secret is null then
    return new;   -- push not configured; it still lands in their tasks
  end if;

  select s.name into subject
  from public.class_subjects s where s.id = new.subject_id;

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
