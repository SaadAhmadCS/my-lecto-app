-- What arrives on a student's phone, and the push that tells them.
-- Run after admin_api.sql.
--
-- Two things:
--
--   my_feed(since)   everything published to my subjects since I last looked
--   notify_posted    a push when a CR announces something urgent
--
-- The whole point of the class is that nobody has to go and look. A student
-- opens Lecto and their tasks, quizzes, timetable and lecture notes are
-- already there. This is the call that does it.

begin;

create or replace function public.my_feed(p_since timestamptz default null)
returns jsonb language sql security definer stable
set search_path = public as $fn$
  with mine as (
    select e.subject_id, s.name as subject_name, s.color, c.name as class_name
    from public.enrollments e
    join public.class_subjects s on s.id = e.subject_id
    join public.classes c on c.id = s.class_id
    where e.user_id = auth.uid() and e.status = 'approved'
  )
  select jsonb_build_object(
    'lectures', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',           lp.id,
                 'subject_id',   lp.subject_id,
                 'subject',      m.subject_name,
                 'color',        m.color,
                 'lecture_date', lp.lecture_date,
                 'title',        lp.title,
                 'author',       lp.author_name,
                 'author_is_me', lp.author_id = auth.uid(),
                 'notes',        lp.notes_markdown,
                 'minutes',      lp.minutes,
                 'thanks',       lp.thanks,
                 'created_at',   lp.created_at
               )
               order by lp.created_at
             )
      from public.lecture_posts lp
      join mine m on m.subject_id = lp.subject_id
      where p_since is null or lp.created_at > p_since
    ), '[]'::jsonb),

    'posts', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',         cp.id,
                 'subject_id', cp.subject_id,
                 'subject',    m.subject_name,
                 'kind',       cp.kind,
                 'title',      cp.title,
                 'body',       cp.body,
                 'due_at',     cp.due_at,
                 'author',     cp.author_name,
                 'urgent',     cp.urgent,
                 'created_at', cp.created_at,
                 -- An edited post has to come through again, or a corrected
                 -- deadline never reaches the phone that already has the
                 -- wrong one.
                 'edited_at',  cp.edited_at
               )
               order by cp.created_at
             )
      from public.class_posts cp
      join mine m on m.subject_id = cp.subject_id
      where p_since is null
         or cp.created_at > p_since
         or cp.edited_at > p_since
    ), '[]'::jsonb),

    'now', now()
  );
$fn$;

revoke all on function public.my_feed(timestamptz) from public;
grant execute on function public.my_feed(timestamptz) to authenticated;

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
-- Already set if you ran push_config.sql before. Otherwise:
--
--   insert into public.push_config (key, value) values
--     ('function_url', 'https://<project>.supabase.co/functions/v1/notify-class'),
--     ('secret', '<the same string as LECTO_PUSH_SECRET>')
--   on conflict (key) do update set value = excluded.value;
