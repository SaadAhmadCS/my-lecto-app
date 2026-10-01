-- Let an enrolment be read together with the person's name.
--
-- Run after class_feed.sql. Small but load-bearing: without it the CR's class
-- manager cannot load at all.
--
-- `enrollments.user_id` and `class_crs.user_id` held a uuid with nothing
-- declared about it, so PostgREST refused to join them to `profiles`:
--
--   PGRST200: Could not find a relationship between 'enrollments' and
--   'profiles' in the schema 'public'
--
-- which the app reported as "Could not load your class". The relationship was
-- always real -- it just was not written down.

begin;

-- Anybody who enrolled before this runs may have no profile row. Give them a
-- placeholder rather than dropping their enrolment: the name is cosmetic, the
-- enrolment is their place in a class.
insert into public.profiles (user_id, display_name)
select distinct e.user_id, 'A classmate'
from public.enrollments e
where not exists (
  select 1 from public.profiles p where p.user_id = e.user_id
)
on conflict (user_id) do nothing;

insert into public.profiles (user_id, display_name)
select distinct c.user_id, 'A class representative'
from public.class_crs c
where not exists (
  select 1 from public.profiles p where p.user_id = c.user_id
)
on conflict (user_id) do nothing;

alter table public.enrollments
  drop constraint if exists enrollments_user_profile_fkey;
alter table public.enrollments
  add constraint enrollments_user_profile_fkey
  foreign key (user_id) references public.profiles(user_id) on delete cascade;

alter table public.class_crs
  drop constraint if exists class_crs_user_profile_fkey;
alter table public.class_crs
  add constraint class_crs_user_profile_fkey
  foreign key (user_id) references public.profiles(user_id) on delete cascade;

-- ---------------------------------------------------------------------------
-- A CR can read the names of the people in their own subjects
-- ---------------------------------------------------------------------------
--
-- The original policy let you read a profile only if you shared an approved
-- enrolment with that person. A CR does not enrol in their own subjects --
-- they run them -- so the approval list would have loaded with every student
-- called "Someone", which is useless for deciding who to let in.

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles
  for select to authenticated using (
    user_id = auth.uid()
    or public.is_admin()
    -- Somebody you share a subject with. This is what puts "notes by Ahmed"
    -- on a shared lecture.
    or exists (
      select 1
      from public.enrollments mine
      join public.enrollments theirs on theirs.subject_id = mine.subject_id
      where mine.user_id = auth.uid()
        and mine.status = 'approved'
        and theirs.user_id = public.profiles.user_id
    )
    -- Somebody who has asked for, or is in, a subject you are the CR of.
    or exists (
      select 1
      from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      join public.class_crs c on c.class_id = s.class_id
      where e.user_id = public.profiles.user_id
        and c.user_id = auth.uid()
    )
    -- Your own CRs, so the class has names on it from the first day.
    or exists (
      select 1
      from public.class_crs c
      join public.class_subjects s on s.class_id = c.class_id
      join public.enrollments e on e.subject_id = s.id
      where c.user_id = public.profiles.user_id
        and e.user_id = auth.uid()
    )
  );

commit;

-- Should both return a row now rather than PGRST200.
select count(*) as enrolments_with_names
from public.enrollments e join public.profiles p on p.user_id = e.user_id;

select count(*) as crs_with_names
from public.class_crs c join public.profiles p on p.user_id = c.user_id;
