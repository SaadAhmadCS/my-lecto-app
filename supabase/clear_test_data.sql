-- Clear what the testing put into BCS-6A, and nothing else.
--
-- Run once, before the class joins.
--
-- What goes:
--   * the two announcements posted while testing
--   * the lecture published while testing
--   * the test student and their phone registration
--   * any CR request that was never a real person
--
-- What stays, because it is real and took work:
--   * the class, its name and its join code
--   * all ten subjects and their weekly timetable
--   * you, as its CR, and your own enrolment
--
-- Nothing on anybody's phone is touched by this. A lecture somebody recorded
-- themselves is theirs and lives only there.

begin;

-- The test student. Deleting the profile cascades to their enrolments.
delete from public.device_tokens
where user_id in (
  select user_id from public.profiles where display_name in ('Bilal', 'Bilal by')
);
delete from public.profiles where display_name in ('Bilal', 'Bilal by');

-- Everything announced or published to BCS-6A so far. The class has not
-- started using it yet, so all of it is test.
delete from public.class_posts
where subject_id in (
  select s.id from public.class_subjects s
  join public.classes c on c.id = s.class_id
  where c.name = 'BCS-6A'
);

delete from public.lecture_posts
where subject_id in (
  select s.id from public.class_subjects s
  join public.classes c on c.id = s.class_id
  where c.name = 'BCS-6A'
);

-- The request made by the REST test, which was never a real person.
delete from public.cr_requests
where section_name = 'TEST-6Z' or roll_no = 'BCS-TEST-001';

commit;

-- What is left. Subjects and slots should be 10 and 13; everything the
-- testing created should be zero.
select c.name,
       c.join_code,
       (select count(*) from public.class_subjects s where s.class_id = c.id)
         as subjects,
       (select count(*) from public.subject_slots sl
        join public.class_subjects s on s.id = sl.subject_id
        where s.class_id = c.id) as weekly_classes,
       (select count(*) from public.class_crs x where x.class_id = c.id) as crs,
       (select count(distinct e.user_id) from public.enrollments e
        join public.class_subjects s on s.id = e.subject_id
        where s.class_id = c.id) as students
from public.classes c;

select (select count(*) from public.lecture_posts) as lectures_left,
       (select count(*) from public.class_posts)   as announcements_left,
       (select count(*) from public.cr_requests)   as cr_requests_left,
       (select count(*) from public.device_tokens) as phones_registered;
