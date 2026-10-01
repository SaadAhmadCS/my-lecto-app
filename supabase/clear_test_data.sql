-- Empty BCS-6A of everything the end-to-end test put in it.
--
-- Run once, before your class joins. It leaves the class, your CR
-- verification and the join code exactly as they are -- only the contents go.
--
-- What it removes:
--   * every subject in BCS-6A, and with it (by cascade) the timetable,
--     the enrolments, the announcements and any shared lectures
--   * the test student's profile and push token
--   * the test CR request from the REST run (section TEST-6Z)
--
-- What it keeps:
--   * the class row, its name and its join code
--   * you, as its CR
--   * telemetry, which is separate and anonymous

begin;

-- The test student. Deleting the profile cascades to their enrolments,
-- because of the foreign key added in fix_profile_links.sql.
delete from public.device_tokens
where user_id in (
  select user_id from public.profiles where display_name = 'Bilal'
);
delete from public.profiles where display_name = 'Bilal';

-- Every subject in the class. class_subjects is the parent of
-- subject_slots, enrollments, lecture_posts and class_posts, all of which
-- cascade, so this one delete empties the class.
delete from public.class_subjects
where class_id in (select id from public.classes where name = 'BCS-6A');

-- The request made by the REST test, which was never a real person.
delete from public.cr_requests
where section_name = 'TEST-6Z' or roll_no = 'BCS-TEST-001';

commit;

-- Should show the class still there, with nothing in it.
select c.name,
       c.join_code,
       (select count(*) from public.class_subjects s where s.class_id = c.id)
         as subjects,
       (select count(*) from public.class_crs x where x.class_id = c.id)
         as crs
from public.classes c;

select count(*) as leftover_requests from public.cr_requests;
select count(*) as leftover_enrolments from public.enrollments;
select count(*) as leftover_posts from public.class_posts;
