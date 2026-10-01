-- What the admin page calls. Run after class_feed.sql.
--
-- Everything here is refused to anybody not in `admins`, and every function
-- is SECURITY DEFINER so the admin can see across classes they are not a
-- member of. That is the whole point of being the admin.
--
--   admin_overview   the dashboard: totals, CR requests, every class, health
--   admin_class      one class in full: subjects, people, what has happened
--   admin_find       look somebody up by name, for when they ask for help
--   admin_activity   daily numbers for the chart
--   decide_cr        approve or refuse a request, with a note back
--   admin_act        the handful of things support actually has to do

begin;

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
                 'created_at',  c.created_at,
                 'crs', coalesce((
                   select jsonb_agg(p.display_name order by p.display_name)
                   from public.class_crs cc
                   left join public.profiles p on p.user_id = cc.user_id
                   where cc.class_id = c.id
                 ), '[]'::jsonb),
                 'subjects',    (select count(*) from public.class_subjects s
                                 where s.class_id = c.id),
                 'no_timetable',(select count(*) from public.class_subjects s
                                 where s.class_id = c.id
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
                   'slots',     (select count(*) from public.subject_slots sl
                                 where sl.subject_id = s.id),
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
                 order by s.name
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
      'recent_lectures', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'subject', s.name,
                   'title',   lp.title,
                   'author',  lp.author_name,
                   'date',    lp.lecture_date,
                   'thanks',  lp.thanks,
                   'at',      lp.created_at
                 ) order by lp.created_at desc
               )
        from (
          select * from public.lecture_posts lp2
          join public.class_subjects s2 on s2.id = lp2.subject_id
          where s2.class_id = c.id
          order by lp2.created_at desc limit 15
        ) lp
        join public.class_subjects s on s.id = lp.subject_id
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
                            'class',    c.name,
                            'class_id', c.id,
                            'subject',  s.name,
                            'status',   e.status,
                            'records',  e.is_recorder,
                            'asked',    e.requested_at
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
                            where e.ts >= d.day and e.ts < d.day + 1),
               'lectures', (select count(*) from public.lecture_posts lp
                            where lp.created_at >= d.day
                              and lp.created_at < d.day + 1),
               'posts',    (select count(*) from public.class_posts cp
                            where cp.created_at >= d.day
                              and cp.created_at < d.day + 1),
               'joined',   (select count(*) from public.enrollments en
                            where en.requested_at >= d.day
                              and en.requested_at < d.day + 1)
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

    when 'approve_all' then
      update public.enrollments e
         set status = 'approved', decided_at = now()
        from public.class_subjects s
       where s.id = e.subject_id
         and s.class_id = p_class
         and e.status = 'pending';
      get diagnostics n = row_count;
      result := jsonb_build_object('approved', n);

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
revoke all on function public.admin_find(text) from public;
revoke all on function public.admin_activity(int) from public;
revoke all on function public.decide_cr(uuid, boolean, text) from public;
revoke all on function public.admin_act(text, uuid, uuid, uuid) from public;

grant execute on function public.admin_overview() to authenticated;
grant execute on function public.admin_class(uuid) to authenticated;
grant execute on function public.admin_find(text) to authenticated;
grant execute on function public.admin_activity(int) to authenticated;
grant execute on function public.decide_cr(uuid, boolean, text) to authenticated;
grant execute on function public.admin_act(text, uuid, uuid, uuid) to authenticated;

commit;
