-- What the admin page calls. Run after class_api.sql.
--
-- Two functions, both refused to anybody who is not in `admins`:
--
--   admin_overview   every CR request, every class, and how alive each one is
--   decide_cr        approve or refuse a request, with a note back
--
-- One call for the whole page rather than a dozen queries, because the page
-- is read on a laptop over a home connection and the interesting question --
-- "is this class actually being used?" -- is a join across four tables.

begin;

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
                 'id',           r.id,
                 'full_name',    r.full_name,
                 'roll_no',      r.roll_no,
                 'university',   r.university,
                 'department',   r.department,
                 'section',      r.section_name,
                 'contact',      r.contact,
                 'vouched_by',   r.vouched_by,
                 'status',       r.status,
                 'asked_at',     r.created_at,
                 'decided_at',   r.decided_at,
                 'note',         r.decided_note,
                 -- Whether this person already runs a class, so approving a
                 -- second request from them is a visible decision.
                 'has_class',    exists (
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
                 'id',         c.id,
                 'name',       c.name,
                 'university', c.university,
                 'department', c.department,
                 'join_code',  c.join_code,
                 'created_at', c.created_at,
                 'crs', coalesce((
                   select jsonb_agg(p.display_name order by p.display_name)
                   from public.class_crs cc
                   left join public.profiles p on p.user_id = cc.user_id
                   where cc.class_id = c.id
                 ), '[]'::jsonb),
                 'subjects',   (select count(*) from public.class_subjects s
                                where s.class_id = c.id),
                 -- Students, counted once however many subjects they take.
                 'students',   (select count(distinct e.user_id)
                                from public.enrollments e
                                join public.class_subjects s
                                  on s.id = e.subject_id
                                where s.class_id = c.id
                                  and e.status = 'approved'),
                 'waiting',    (select count(distinct e.user_id)
                                from public.enrollments e
                                join public.class_subjects s
                                  on s.id = e.subject_id
                                where s.class_id = c.id
                                  and e.status = 'pending'),
                 'recorders',  (select count(distinct e.user_id)
                                from public.enrollments e
                                join public.class_subjects s
                                  on s.id = e.subject_id
                                where s.class_id = c.id and e.is_recorder),
                 -- The only number that says whether the class is alive.
                 'lectures_7d',(select count(*)
                                from public.lecture_posts lp
                                join public.class_subjects s
                                  on s.id = lp.subject_id
                                where s.class_id = c.id
                                  and lp.created_at > now() - interval '7 days'),
                 'posts_7d',   (select count(*)
                                from public.class_posts cp
                                join public.class_subjects s
                                  on s.id = cp.subject_id
                                where s.class_id = c.id
                                  and cp.created_at > now() - interval '7 days'),
                 'last_lecture', (select max(lp.created_at)
                                  from public.lecture_posts lp
                                  join public.class_subjects s
                                    on s.id = lp.subject_id
                                  where s.class_id = c.id)
               )
               order by c.created_at desc
             )
      from public.classes c
    ), '[]'::jsonb),

    'totals', jsonb_build_object(
      'classes',  (select count(*) from public.classes),
      'students', (select count(distinct user_id) from public.enrollments
                   where status = 'approved'),
      'waiting',  (select count(*) from public.enrollments
                   where status = 'pending'),
      'lectures', (select count(*) from public.lecture_posts),
      'posts',    (select count(*) from public.class_posts),
      'pending_crs', (select count(*) from public.cr_requests
                      where status = 'pending')
    )
  );
end;
$fn$;

-- Approve or refuse. The note is what the person sees in the app, so it is
-- worth writing a sentence rather than leaving them guessing.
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

revoke all on function public.admin_overview() from public;
revoke all on function public.decide_cr(uuid, boolean, text) from public;
grant execute on function public.admin_overview() to authenticated;
grant execute on function public.decide_cr(uuid, boolean, text) to authenticated;

commit;
