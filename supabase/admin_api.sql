-- What the admin page calls. Run after class_feed.sql.
--
-- Everything here is refused to anybody not in `admins`, and every function
-- is SECURITY DEFINER so the admin can see across classes they are not a
-- member of. That is the whole point of being the admin.
--
--   admin_overview   the dashboard: totals, CR requests, every class, health
--   admin_class      one class in full: subjects, people, what has happened
--   admin_subject    one subject: who is in it, who is waiting, who records
--   admin_find       look somebody up by name, for when they ask for help
--   admin_activity   daily numbers for the chart
--   decide_cr        approve or refuse a request, with a note back
--   admin_act        the handful of things support actually has to do
--
-- Needs new_view_code() from study_site.sql for its 'new_view_code' action.
-- Run that file first if you have not.

begin;

-- The study site's read-only code. Declared here as well as in
-- study_site.sql, because these files get pasted into the SQL editor in
-- whatever order somebody remembers, and neither should fail because the
-- other has not been run yet.
alter table public.classes add column if not exists view_code text;

-- ---------------------------------------------------------------------------
-- The dashboard
-- ---------------------------------------------------------------------------

create or replace function public.admin_overview()
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  return jsonb_build_object(
    'requests', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',         r.id,
                 'full_name',  r.full_name,
                 'roll_no',    r.roll_no,
                 'university', r.university,
                 'department', r.department,
                 'section',    r.section_name,
                 'contact',    r.contact,
                 'vouched_by', r.vouched_by,
                 'status',     r.status,
                 'asked_at',   r.created_at,
                 'decided_at', r.decided_at,
                 'note',       r.decided_note,
                 'has_class',  exists (
                                 select 1 from public.classes c
                                 where c.created_by = r.user_id
                               )
               )
               order by
                 case r.status when 'pending' then 0 else 1 end,
                 r.created_at desc
             )
      from public.cr_requests r
    ), '[]'::jsonb),

    'classes', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',          c.id,
                 'name',        c.name,
                 'university',  c.university,
                 'department',  c.department,
                 'join_code',   c.join_code,
                 'view_code',   c.view_code,
                 'created_at',  c.created_at,
                 'crs', coalesce((
                   select jsonb_agg(p.display_name order by p.display_name)
                   from public.class_crs cc
                   left join public.profiles p on p.user_id = cc.user_id
                   where cc.class_id = c.id
                 ), '[]'::jsonb),
                 -- This semester's. An ended subject has no timetable on
                 -- purpose, and is not a gap to chase.
                 'subjects',    (select count(*) from public.class_subjects s
                                 where s.class_id = c.id and s.ended_at is null),
                 'no_timetable',(select count(*) from public.class_subjects s
                                 where s.class_id = c.id
                                   and s.ended_at is null
                                   and not exists (
                                     select 1 from public.subject_slots sl
                                     where sl.subject_id = s.id)),
                 'students',    (select count(distinct e.user_id)
                                 from public.enrollments e
                                 join public.class_subjects s on s.id = e.subject_id
                                 where s.class_id = c.id and e.status = 'approved'),
                 'waiting',     (select count(*)
                                 from public.enrollments e
                                 join public.class_subjects s on s.id = e.subject_id
                                 where s.class_id = c.id and e.status = 'pending'),
                 'recorders',   (select count(distinct e.user_id)
                                 from public.enrollments e
                                 join public.class_subjects s on s.id = e.subject_id
                                 where s.class_id = c.id and e.is_recorder),
                 'lectures_7d', (select count(*)
                                 from public.lecture_posts lp
                                 join public.class_subjects s on s.id = lp.subject_id
                                 where s.class_id = c.id
                                   and lp.created_at > now() - interval '7 days'),
                 'posts_7d',    (select count(*)
                                 from public.class_posts cp
                                 join public.class_subjects s on s.id = cp.subject_id
                                 where s.class_id = c.id
                                   and cp.created_at > now() - interval '7 days'),
                 'last_lecture',(select max(lp.created_at)
                                 from public.lecture_posts lp
                                 join public.class_subjects s on s.id = lp.subject_id
                                 where s.class_id = c.id)
               )
               order by c.created_at desc
             )
      from public.classes c
    ), '[]'::jsonb),

    'totals', jsonb_build_object(
      'pending_crs', (select count(*) from public.cr_requests
                      where status = 'pending'),
      'classes',     (select count(*) from public.classes),
      'students',    (select count(distinct user_id) from public.enrollments
                      where status = 'approved'),
      'waiting',     (select count(*) from public.enrollments
                      where status = 'pending'),
      'lectures',    (select count(*) from public.lecture_posts),
      'posts',       (select count(*) from public.class_posts),
      'recorders',   (select count(distinct user_id) from public.enrollments
                      where is_recorder),
      'phones',      (select count(*) from public.device_tokens)
    ),

    -- Where the app itself stands. Only from installs that agreed to be
    -- counted; the rest are invisible here by design.
    'health', jsonb_build_object(
      'installs',     (select count(*) from public.installs),
      'active_7d',    (select count(*) from public.installs
                       where last_seen > now() - interval '7 days'),
      'active_30d',   (select count(*) from public.installs
                       where last_seen > now() - interval '30 days'),
      'new_7d',       (select count(*) from public.installs
                       where first_seen > now() - interval '7 days'),
      'versions', coalesce((
        select jsonb_agg(v order by v->>'count' desc)
        from (
          select jsonb_build_object(
                   'version', coalesce(app_version, 'unknown'),
                   'count', count(*)
                 ) as v
          from public.installs
          where last_seen > now() - interval '30 days'
          group by app_version
        ) t
      ), '[]'::jsonb),
      'devices', coalesce((
        select jsonb_agg(d order by d->>'count' desc)
        from (
          select jsonb_build_object(
                   'model', coalesce(device_model, 'unknown'),
                   'count', count(*)
                 ) as d
          from public.installs
          where last_seen > now() - interval '30 days'
          group by device_model
          limit 12
        ) t
      ), '[]'::jsonb)
    )
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- One class, in full
-- ---------------------------------------------------------------------------
--
-- What a CR means when they say "something is wrong with my class".

create or replace function public.admin_class(p_class uuid)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  return (
    select jsonb_build_object(
      'id',        c.id,
      'name',      c.name,
      'join_code', c.join_code,
      'view_code', c.view_code,
      'university', c.university,
      'department', c.department,
      'created_at', c.created_at,
      'subjects', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',        s.id,
                   'name',      s.name,
                   'teacher',   s.teacher,
                   'is_lab',    s.is_lab,
                   'ended_as',  s.ended_as,
                   'ended_at',  s.ended_at,
                   'slots',     (select count(*) from public.subject_slots sl
                                 where sl.subject_id = s.id),
                   -- The weekly times themselves, not only how many there
                   -- are. "The timetable is wrong" is the commonest thing a
                   -- CR says, and the portal could not show the timetable.
                   'times', coalesce((
                     select jsonb_agg(
                              jsonb_build_object(
                                'weekday', sl.weekday,
                                'start',   sl.start_minute,
                                'end',     sl.end_minute,
                                'room',    sl.room
                              ) order by sl.weekday, sl.start_minute
                            )
                     from public.subject_slots sl where sl.subject_id = s.id
                   ), '[]'::jsonb),
                   'students',  (select count(*) from public.enrollments e
                                 where e.subject_id = s.id
                                   and e.status = 'approved'),
                   'waiting',   (select count(*) from public.enrollments e
                                 where e.subject_id = s.id
                                   and e.status = 'pending'),
                   'recorders', coalesce((
                     select jsonb_agg(p.display_name)
                     from public.enrollments e
                     left join public.profiles p on p.user_id = e.user_id
                     where e.subject_id = s.id and e.is_recorder
                   ), '[]'::jsonb),
                   'last_lecture', (select max(lp.lecture_date)
                                    from public.lecture_posts lp
                                    where lp.subject_id = s.id)
                 )
                 order by (s.ended_at is not null), s.ended_at desc, s.name
               )
        from public.class_subjects s where s.class_id = c.id
      ), '[]'::jsonb),
      -- Everybody in the class, counted once, with what they are doing in it.
      'people', coalesce((
        select jsonb_agg(x order by x->>'name')
        from (
          select jsonb_build_object(
                   'user_id',  e.user_id,
                   'name',     coalesce(p.display_name, 'Someone'),
                   'subjects', count(*) filter (where e.status = 'approved'),
                   'waiting',  count(*) filter (where e.status = 'pending'),
                   'records',  count(*) filter (where e.is_recorder),
                   'is_cr',    exists (
                                 select 1 from public.class_crs cc
                                 where cc.class_id = c.id
                                   and cc.user_id = e.user_id
                               ),
                   'joined',   min(e.requested_at)
                 ) as x
          from public.enrollments e
          join public.class_subjects s on s.id = e.subject_id
          left join public.profiles p on p.user_id = e.user_id
          where s.class_id = c.id
          group by e.user_id, p.display_name, c.id
        ) t
      ), '[]'::jsonb),
      -- `select *` across a join gave this derived table two columns called
      -- `created_at` and two called `id`, so every reference to one of them
      -- was ambiguous and the whole function raised 42702. Nothing in the
      -- portal that opened a class worked, and the page said nothing about
      -- it. Naming each column is the fix, and it also hands back the id so
      -- a lecture published by mistake can be taken down.
      'recent_lectures', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',      l.id,
                   'subject', l.subject,
                   'title',   l.title,
                   'author',  l.author,
                   'date',    l.lecture_date,
                   'thanks',  l.thanks,
                   'at',      l.at
                 ) order by l.at desc
               )
        from (
          select lp.id,
                 s.name         as subject,
                 lp.title,
                 lp.author_name as author,
                 lp.lecture_date,
                 lp.thanks,
                 lp.created_at  as at
          from public.lecture_posts lp
          join public.class_subjects s on s.id = lp.subject_id
          where s.class_id = c.id
          order by lp.created_at desc
          limit 15
        ) l
      ), '[]'::jsonb),
      'recent_posts', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',      cp.id,
                   'subject', s.name,
                   'kind',    cp.kind,
                   'title',   cp.title,
                   'author',  cp.author_name,
                   'due',     cp.due_at,
                   'urgent',  cp.urgent,
                   'at',      cp.created_at
                 ) order by cp.created_at desc
               )
        from public.class_posts cp
        join public.class_subjects s on s.id = cp.subject_id
        where s.class_id = c.id
          and cp.created_at > now() - interval '60 days'
      ), '[]'::jsonb)
    )
    from public.classes c where c.id = p_class
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- One subject, in full
-- ---------------------------------------------------------------------------
--
-- The level everything actually happens at. Enrolment is approved per
-- subject, recording is named per subject, and a lecture belongs to one --
-- so "nobody is recording Databases" and "she is still waiting for Networks"
-- are both answered here and nowhere else.

create or replace function public.admin_subject(p_subject uuid)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  return (
    select jsonb_build_object(
      'id',       s.id,
      'class_id', s.class_id,
      'class',    c.name,
      'name',     s.name,
      'teacher',  s.teacher,
      'is_lab',   s.is_lab,
      'times', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'weekday', sl.weekday,
                   'start',   sl.start_minute,
                   'end',     sl.end_minute,
                   'room',    sl.room
                 ) order by sl.weekday, sl.start_minute
               )
        from public.subject_slots sl where sl.subject_id = s.id
      ), '[]'::jsonb),
      -- Waiting first: they are the ones being kept out of their own class.
      'people', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'user_id', e.user_id,
                   'name',    coalesce(p.display_name, 'Someone'),
                   'status',  e.status,
                   'records', e.is_recorder,
                   'asked',   e.requested_at
                 ) order by (e.status = 'pending') desc,
                            coalesce(p.display_name, 'Someone')
               )
        from public.enrollments e
        left join public.profiles p on p.user_id = e.user_id
        where e.subject_id = s.id
      ), '[]'::jsonb),
      'lectures', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',     l.id,
                   'title',  l.title,
                   'author', l.author,
                   'date',   l.lecture_date,
                   'thanks', l.thanks,
                   'at',     l.at
                 ) order by l.at desc
               )
        from (
          select lp.id, lp.title, lp.author_name as author, lp.lecture_date,
                 lp.thanks, lp.created_at as at
          from public.lecture_posts lp
          where lp.subject_id = s.id
          order by lp.created_at desc
          limit 20
        ) l
      ), '[]'::jsonb)
    )
    from public.class_subjects s
    join public.classes c on c.id = s.class_id
    where s.id = p_subject
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Looking somebody up
-- ---------------------------------------------------------------------------
--
-- For the message that starts "my app is not showing the timetable". Answers
-- the only question worth asking first: what is this person actually in?

create or replace function public.admin_find(p_query text)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  q text := '%' || trim(coalesce(p_query, '')) || '%';
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;
  if length(trim(coalesce(p_query, ''))) < 2 then
    return '[]'::jsonb;
  end if;

  return coalesce((
    select jsonb_agg(x order by x->>'name')
    from (
      select jsonb_build_object(
               'user_id', p.user_id,
               'name',    p.display_name,
               'since',   p.created_at,
               'is_cr',   exists (select 1 from public.class_crs cc
                                  where cc.user_id = p.user_id),
               'has_phone', exists (select 1 from public.device_tokens d
                                    where d.user_id = p.user_id),
               'enrolments', coalesce((
                 select jsonb_agg(
                          jsonb_build_object(
                            'class',      c.name,
                            'class_id',   c.id,
                            'subject',    s.name,
                            -- So support can approve the one subject they are
                            -- stuck on from here, which is where the message
                            -- "my app is not showing Networks" ends up.
                            'subject_id', s.id,
                            'status',     e.status,
                            'records',    e.is_recorder,
                            'asked',      e.requested_at
                          ) order by c.name, s.name
                        )
                 from public.enrollments e
                 join public.class_subjects s on s.id = e.subject_id
                 join public.classes c on c.id = s.class_id
                 where e.user_id = p.user_id
               ), '[]'::jsonb),
               'shared', (select count(*) from public.lecture_posts lp
                          where lp.author_id = p.user_id)
             ) as x
      from public.profiles p
      where p.display_name ilike q
      limit 25
    ) t
  ), '[]'::jsonb);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- The chart
-- ---------------------------------------------------------------------------

create or replace function public.admin_activity(p_days int default 30)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  days int := least(greatest(coalesce(p_days, 30), 7), 90);
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  return coalesce((
    select jsonb_agg(
             jsonb_build_object(
               'day',      to_char(d.day, 'YYYY-MM-DD'),
               'active',   (select count(distinct e.install_id)
                            from public.events e
                            where e.ts >= d.day and e.ts < d.day + interval '1 day'),
               'lectures', (select count(*) from public.lecture_posts lp
                            where lp.created_at >= d.day
                              and lp.created_at < d.day + interval '1 day'),
               'posts',    (select count(*) from public.class_posts cp
                            where cp.created_at >= d.day
                              and cp.created_at < d.day + interval '1 day'),
               'joined',   (select count(*) from public.enrollments en
                            where en.requested_at >= d.day
                              and en.requested_at < d.day + interval '1 day')
             ) order by d.day
           )
    from generate_series(
           (current_date - (days - 1))::timestamptz,
           current_date::timestamptz,
           interval '1 day'
         ) as d(day)
  ), '[]'::jsonb);
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Deciding, and the few things support has to do
-- ---------------------------------------------------------------------------

create or replace function public.decide_cr(
  p_request uuid,
  p_approve boolean,
  p_note    text default null
)
returns void language plpgsql security definer
set search_path = public as $fn$
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  update public.cr_requests
     set status       = case when p_approve then 'approved' else 'refused' end,
         decided_at   = now(),
         decided_note = nullif(trim(coalesce(p_note, '')), '')
   where id = p_request;

  if not found then
    raise exception 'no such request';
  end if;
end;
$fn$;

-- The small set of fixes that a message to support actually asks for.
--
-- One function rather than five, because each is a single statement and the
-- admin check belongs in one place.
--
--   new_code        the code leaked, or the class is being re-run
--   approve_all     a CR went quiet and students are stuck waiting
--   make_cr         the CR graduated and somebody else is doing it now
--   drop_post       a wrong deadline that forty people can see
--   delete_class    the class was a mistake, or a test
create or replace function public.admin_act(
  p_action text,
  p_class  uuid default null,
  p_user   uuid default null,
  p_id     uuid default null
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  result jsonb := '{}'::jsonb;
  code   text;
  n      int;
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  case p_action
    when 'new_code' then
      code := public.new_join_code();
      update public.classes set join_code = code where id = p_class;
      result := jsonb_build_object('join_code', code);

    -- The study site's code, changed on its own. Doing this does not touch
    -- the join code, so nobody is thrown out of the class and nobody who was
    -- about to join has to be given anything new -- only the people reading
    -- on a laptop need the new one.
    when 'new_view_code' then
      code := public.new_view_code();
      update public.classes set view_code = code where id = p_class;
      result := jsonb_build_object('view_code', code);

    when 'approve_all' then
      update public.enrollments e
         set status = 'approved', decided_at = now()
        from public.class_subjects s
       where s.id = e.subject_id
         and s.class_id = p_class
         and e.status = 'pending';
      get diagnostics n = row_count;
      result := jsonb_build_object('approved', n);

    -- One subject's queue. A CR who has stopped approving usually has one
    -- subject nobody can get into, not a whole class.
    when 'approve_subject' then
      update public.enrollments
         set status = 'approved', decided_at = now()
       where subject_id = p_id and status = 'pending';
      get diagnostics n = row_count;
      result := jsonb_build_object('approved', n);

    when 'approve_one' then
      update public.enrollments
         set status = 'approved', decided_at = now()
       where subject_id = p_id and user_id = p_user;
      get diagnostics n = row_count;
      if n = 0 then
        raise exception 'they have not asked for that subject';
      end if;

    when 'remove_enrolment' then
      delete from public.enrollments
       where subject_id = p_id and user_id = p_user;
      get diagnostics n = row_count;
      if n = 0 then
        raise exception 'they are not in that subject';
      end if;

    -- Naming a recorder is the CR's job, but a subject with nobody recording
    -- is the one failure the class feels every week, so support can do it.
    -- Approving them at the same time: somebody has to be in the subject to
    -- record it, and doing one without the other is never what was meant.
    when 'set_recorder' then
      update public.enrollments
         set is_recorder = true,
             status      = 'approved',
             decided_at  = coalesce(decided_at, now())
       where subject_id = p_id and user_id = p_user;
      get diagnostics n = row_count;
      if n = 0 then
        raise exception 'they have not asked for that subject';
      end if;

    when 'clear_recorder' then
      update public.enrollments set is_recorder = false
       where subject_id = p_id and user_id = p_user;

    -- A lecture published to the wrong subject, or notes that came back
    -- wrong. It leaves everybody's phone the next time they open the app.
    when 'drop_lecture' then
      delete from public.lecture_posts where id = p_id;
      get diagnostics n = row_count;
      if n = 0 then
        raise exception 'no such lecture';
      end if;

    -- Somebody who joined the wrong section. Their own recordings and notes
    -- live on their phone and are not touched; this only takes them out of
    -- this class's subjects.
    when 'remove_person' then
      delete from public.enrollments e
       using public.class_subjects s
       where s.id = e.subject_id
         and s.class_id = p_class
         and e.user_id = p_user;
      get diagnostics n = row_count;
      delete from public.class_crs
       where class_id = p_class and user_id = p_user;
      result := jsonb_build_object('removed', n);

    when 'make_cr' then
      insert into public.class_crs (class_id, user_id)
      values (p_class, p_user)
      on conflict do nothing;

    when 'remove_cr' then
      delete from public.class_crs
       where class_id = p_class and user_id = p_user;

    when 'drop_post' then
      delete from public.class_posts where id = p_id;

    when 'delete_class' then
      delete from public.classes where id = p_class;

    else
      raise exception 'unknown action %', p_action;
  end case;

  return result;
end;
$fn$;

revoke all on function public.admin_overview() from public;
revoke all on function public.admin_class(uuid) from public;
revoke all on function public.admin_subject(uuid) from public;
revoke all on function public.admin_find(text) from public;
revoke all on function public.admin_activity(int) from public;
revoke all on function public.decide_cr(uuid, boolean, text) from public;
revoke all on function public.admin_act(text, uuid, uuid, uuid) from public;

grant execute on function public.admin_overview() to authenticated;
grant execute on function public.admin_class(uuid) to authenticated;
grant execute on function public.admin_subject(uuid) to authenticated;
grant execute on function public.admin_find(text) to authenticated;
grant execute on function public.admin_activity(int) to authenticated;
grant execute on function public.decide_cr(uuid, boolean, text) to authenticated;
grant execute on function public.admin_act(text, uuid, uuid, uuid) to authenticated;


-- ---------------------------------------------------------------------------
-- A whole class as one file
-- ---------------------------------------------------------------------------
--
-- For the admin page's "Download a copy", before deleting a class or just to
-- keep one. Everything the class shares, including the lecture notes and the
-- announcements, so the class could be put back by hand. Names come from
-- profiles; no push tokens and nothing from anybody's phone.
create or replace function public.admin_export(p_class uuid)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  select jsonb_build_object(
    'class', to_jsonb(c),
    'crs', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', cc.user_id,
               'name',    coalesce(p.display_name, 'Someone')))
      from public.class_crs cc
      left join public.profiles p on p.user_id = cc.user_id
      where cc.class_id = c.id), '[]'::jsonb),
    'subjects', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.class_subjects s where s.class_id = c.id), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(to_jsonb(sl) order by sl.subject_id, sl.weekday, sl.start_minute)
      from public.subject_slots sl
      join public.class_subjects s on s.id = sl.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'enrollments', coalesce((
      select jsonb_agg(to_jsonb(e) || jsonb_build_object(
               'name', coalesce(p.display_name, 'Someone')))
      from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      left join public.profiles p on p.user_id = e.user_id
      where s.class_id = c.id), '[]'::jsonb),
    'lectures', coalesce((
      select jsonb_agg(to_jsonb(l) order by l.lecture_date, l.created_at)
      from public.lecture_posts l
      join public.class_subjects s on s.id = l.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'posts', coalesce((
      select jsonb_agg(to_jsonb(cp) order by cp.created_at)
      from public.class_posts cp
      join public.class_subjects s on s.id = cp.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'made_at', now()
  )
  into out
  from public.classes c
  where c.id = p_class;

  if out is null then
    raise exception 'That class no longer exists.';
  end if;
  return out;
end;
$fn$;

revoke all on function public.admin_export(uuid) from public;
grant execute on function public.admin_export(uuid) to authenticated;

commit;
