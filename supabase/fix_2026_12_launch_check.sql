-- Two fixes found by walking every kind of person through the server.
--
-- Run once in the Supabase SQL Editor, after fix_2026_12_next_semester.sql.
-- Safe to run again. Changes no rows.
--
-- 1. Urgent announcements must never fail because of push. An announcement
--    marked urgent goes through a trigger that sends the push. If
--    push_config.sql was never run on the project, that table does not exist
--    and the trigger refused the whole announcement: the CR saw an error and
--    nobody got the assignment. Now the post is always saved (it lands in
--    everyone's Tasks) and only the push is skipped, whatever went wrong.
--
-- 2. "New subjects" means new. Lecto 1.3.4 offers a student the subjects of
--    their class they are not in. It offered every one of them, including
--    those the student saw when joining and chose not to take, so updating
--    to 1.3.4 told students about subjects that were there all along. Now
--    only subjects the CR added after the student last picked are offered.

begin;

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

create or replace function public.my_classes(p_version int default 1)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  mine   jsonb;
  offers jsonb;
begin
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'subject_id',  s.id,
        'subject',     s.name,
        'teacher',     s.teacher,
        'color',       s.color,
        'is_lab',      s.is_lab,
        'class_id',    c.id,
        'class_name',  c.name,
        'status',      e.status,
        'is_recorder', e.is_recorder,
        'is_cr',       public.is_cr(c.id),
        'ended_as',    s.ended_as,
        'ended_at',    s.ended_at,
        'slots', coalesce((
          select jsonb_agg(
                   jsonb_build_object(
                     'weekday', sl.weekday,
                     'start',   sl.start_minute,
                     'end',     sl.end_minute,
                     'room',    sl.room
                   )
                   order by sl.weekday, sl.start_minute
                 )
          from public.subject_slots sl
          where sl.subject_id = s.id and s.ended_at is null
        ), '[]'::jsonb)
      )
      order by c.name, s.name
    ),
    '[]'::jsonb
  )
  into mine
  from public.enrollments e
  join public.class_subjects s on s.id = e.subject_id
  join public.classes c on c.id = s.class_id
  where e.user_id = auth.uid();

  if coalesce(p_version, 1) < 2 then
    return mine;
  end if;

  -- Running subjects of a class they are in, that they have not asked for,
  -- left, been taken out of or been refused, and that the CR added after
  -- they last picked their subjects there. One they saw when picking and
  -- left unticked was a no; offering it as new would be noise, and on the
  -- day 1.3.4 arrived it would have told half the class about subjects that
  -- were there all along.
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'subject_id', s.id,
        'subject',    s.name,
        'teacher',    s.teacher,
        'color',      s.color,
        'is_lab',     s.is_lab,
        'class_id',   c.id,
        'class_name', c.name
      )
      order by c.name, s.name
    ),
    '[]'::jsonb
  )
  into offers
  from public.class_subjects s
  join public.classes c on c.id = s.class_id
  where s.ended_at is null
    and public.in_class(c.id)
    and not exists (
      select 1 from public.enrollments e
      where e.subject_id = s.id and e.user_id = auth.uid()
    )
    and not exists (
      select 1 from public.enrol_gone g
      where g.subject_id = s.id and g.user_id = auth.uid()
    )
    and s.created_at > (
      select max(e.requested_at)
      from public.enrollments e
      join public.class_subjects mine on mine.id = e.subject_id
      where mine.class_id = c.id and e.user_id = auth.uid()
    );

  return jsonb_build_object('subjects', mine, 'offers', offers);
end;
$fn$;

revoke all on function public.my_classes(int) from public;
grant execute on function public.my_classes(int) to authenticated;

commit;

notify pgrst, 'reload schema';
