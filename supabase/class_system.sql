-- The class system: a CR verified by the admin, subjects, per-subject
-- enrolment, and the lectures a recorder publishes to everybody.
--
-- Run this once, in the SQL editor. It REPLACES the old class tables
-- (sections / members / announcements / shared_notes / lecture_claims) and
-- everything in them, which is deliberate: classes are now created by a
-- verified CR rather than by whoever holds a code, so nothing from before is
-- worth keeping. Telemetry is untouched -- different tables, already anonymous.
--
-- The shape, in one breath: a student installs the app and is alone in it.
-- A CR asks to be verified; the admin approves; the CR makes a class, puts
-- its subjects and their weekly timetable in, and hands out a code. A student
-- enters the code and ticks the subjects they take. The CR approves each one.
-- From then on that student's app fills itself: the timetable, the rooms, the
-- reminders, and every lecture a recorder publishes.

begin;

-- ---------------------------------------------------------------------------
-- Out with the old
-- ---------------------------------------------------------------------------

drop table if exists public.lecture_claims cascade;
drop table if exists public.shared_notes   cascade;
drop table if exists public.announcements  cascade;
drop table if exists public.members        cascade;
drop table if exists public.sections       cascade;

drop function if exists public.join_section(text, text)         cascade;
drop function if exists public.lecture_status(uuid, text, date)  cascade;
drop function if exists public.is_member(uuid)                   cascade;
drop function if exists public.may_post(uuid)                    cascade;
drop function if exists public.is_admin()                        cascade;

-- ---------------------------------------------------------------------------
-- Who people are
-- ---------------------------------------------------------------------------
--
-- One name per person, not one per class. A student in two sections is the
-- same student, and their name on a published lecture should not depend on
-- which class they published it to.

create table if not exists public.profiles (
  user_id      uuid primary key,
  display_name text not null,
  created_at   timestamptz not null default now()
);

-- Whoever runs the app. Deliberately its own table rather than a flag on a
-- membership row: being the person who runs Lecto is not a fact about one
-- class, and it has to survive that class being deleted.
create table if not exists public.admins (
  user_id    uuid primary key,
  note       text,
  created_at timestamptz not null default now()
);

create or replace function public.is_admin()
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (select 1 from public.admins where user_id = auth.uid());
$fn$;

-- ---------------------------------------------------------------------------
-- Becoming a CR
-- ---------------------------------------------------------------------------
--
-- Anybody can ask. Only the admin can agree, because "I am the CR" is a claim
-- about the world that no amount of code can check -- so the app collects
-- enough for a person to check it, and then gets out of the way.

create table if not exists public.cr_requests (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null,
  full_name    text not null,
  roll_no      text not null,
  university   text not null,
  department   text not null,
  section_name text not null,
  contact      text not null,   -- phone or email, so you can confirm
  vouched_by   text,            -- a teacher, the last CR, anyone you know
  status       text not null default 'pending',  -- pending|approved|refused
  decided_at   timestamptz,
  decided_note text,
  created_at   timestamptz not null default now()
);

create index if not exists idx_cr_requests_pending
  on public.cr_requests (created_at) where status = 'pending';

-- One open request per person: asking twice should change the first ask, not
-- queue a second one for the admin to wade through.
create unique index if not exists idx_cr_requests_one_open
  on public.cr_requests (user_id) where status = 'pending';

-- ---------------------------------------------------------------------------
-- A class
-- ---------------------------------------------------------------------------

create table if not exists public.classes (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,            -- "BCS-6A"
  university text not null,
  department text not null,
  join_code  text not null unique,
  created_by uuid not null,
  created_at timestamptz not null default now()
);

-- The CRs. Two of them, usually: the one the admin verified, and whoever that
-- person names. Separate from enrolment because being a CR is about the class,
-- while enrolment is about one subject.
create table if not exists public.class_crs (
  class_id uuid not null references public.classes(id) on delete cascade,
  user_id  uuid not null,
  added_at timestamptz not null default now(),
  primary key (class_id, user_id)
);

create table if not exists public.class_subjects (
  id         uuid primary key default gen_random_uuid(),
  class_id   uuid not null references public.classes(id) on delete cascade,
  name       text not null,
  teacher    text,
  color      text not null default '#6366F1',
  is_lab     boolean not null default false,
  created_at timestamptz not null default now()
  -- One subject of a name at a time, among those still running: see
  -- idx_class_subjects_current_name under Semesters, below.
);

-- When this subject meets. The CR types it once and forty students stop
-- typing it at all -- and a room change reaches all of them.
create table if not exists public.subject_slots (
  id           uuid primary key default gen_random_uuid(),
  subject_id   uuid not null
                 references public.class_subjects(id) on delete cascade,
  weekday      int not null check (weekday between 1 and 7),  -- 1 = Monday
  start_minute int not null check (start_minute between 0 and 1439),
  end_minute   int not null check (end_minute between 1 and 1440),
  room         text,
  created_at   timestamptz not null default now(),
  check (end_minute > start_minute)
);

create index if not exists idx_slots_subject on public.subject_slots (subject_id);

-- ---------------------------------------------------------------------------
-- Enrolment, one subject at a time
-- ---------------------------------------------------------------------------
--
-- A student takes six courses and may take them across two sections. Approval
-- is per subject because that is the unit a CR actually knows about: they can
-- say who is in their Database Systems class, not who "is in the class".

create table if not exists public.enrollments (
  subject_id   uuid not null
                 references public.class_subjects(id) on delete cascade,
  user_id      uuid not null,
  status       text not null default 'pending',   -- pending | approved
  -- Named by the CR as responsible for recording this subject. It does not
  -- gate publishing -- anyone approved may -- it says who the class is
  -- counting on, so a missing lecture is somebody's job rather than nobody's.
  is_recorder  boolean not null default false,
  requested_at timestamptz not null default now(),
  decided_at   timestamptz,
  primary key (subject_id, user_id)
);

create index if not exists idx_enrollments_user on public.enrollments (user_id);
create index if not exists idx_enrollments_pending
  on public.enrollments (subject_id) where status = 'pending';

-- ---------------------------------------------------------------------------
-- What fills the class's phones
-- ---------------------------------------------------------------------------

-- A lecture a recorder turned into notes. One per subject per day, so the
-- second recorder to arrive is told it is already done rather than finding
-- out after an evening of work.
create table if not exists public.lecture_posts (
  id             uuid primary key default gen_random_uuid(),
  subject_id     uuid not null
                   references public.class_subjects(id) on delete cascade,
  lecture_date   date not null,
  author_id      uuid not null,
  author_name    text not null,
  title          text not null,
  notes_markdown text not null,
  minutes        int,
  has_transcript boolean not null default false,
  thanks         int not null default 0,
  created_at     timestamptz not null default now(),
  unique (subject_id, lecture_date)
);

create index if not exists idx_lecture_posts_subject
  on public.lecture_posts (subject_id, lecture_date desc);

-- Somebody saying thank you. Its own table so one person counts once.
create table if not exists public.lecture_thanks (
  post_id uuid not null references public.lecture_posts(id) on delete cascade,
  user_id uuid not null,
  primary key (post_id, user_id)
);

-- What a CR announces: an assignment, a quiz, a cancelled class. These do not
-- go to a feed -- they land in the student's own Tasks and Quizzes, which is
-- the whole point of the thing.
create table if not exists public.class_posts (
  id          uuid primary key default gen_random_uuid(),
  subject_id  uuid not null
                references public.class_subjects(id) on delete cascade,
  kind        text not null,  -- assignment|quiz|slides|cancelled|notice
  title       text not null,
  body        text,
  due_at      timestamptz,
  author_id   uuid not null,
  author_name text not null,
  urgent      boolean not null default false,
  created_at  timestamptz not null default now(),
  edited_at   timestamptz,
  edited_by   text
);

create index if not exists idx_class_posts_subject
  on public.class_posts (subject_id, created_at desc);

-- Where to reach a phone. Keyed by the phone rather than by a class, since a
-- student may be in several and would otherwise be registered once per class.
create table if not exists public.device_tokens (
  token      text primary key,
  user_id    uuid not null,
  platform   text not null default 'android',
  updated_at timestamptz not null default now()
);

create index if not exists idx_tokens_user on public.device_tokens (user_id);

-- ---------------------------------------------------------------------------
-- Semesters
-- ---------------------------------------------------------------------------
--
-- A class goes on from one semester to the next: BCS-6A becomes BCS-7A, with
-- new subjects. The old subjects are ended, not deleted. Their lectures and
-- announcements stay where the class can read them, phones file them away
-- under the name they ended as, and their timetable stops.

alter table public.class_subjects add column if not exists ended_at timestamptz;

-- What the class was called when this subject ended, like "BCS-6A". Phones
-- file the subject under it.
alter table public.class_subjects add column if not exists ended_as text;

-- Its weekly times as they were, so a subject ended by mistake comes back
-- with its timetable.
alter table public.class_subjects add column if not exists ended_slots jsonb;

-- One subject of a name among those still running. "Final Year Project" in
-- the 7th semester and again in the 8th is two subjects, and the old unique
-- (class_id, name) refused the second.
do $do$
declare
  c text;
begin
  for c in
    select con.conname
    from pg_constraint con
    where con.conrelid = 'public.class_subjects'::regclass
      and con.contype = 'u'
      and (select array_agg(att.attname::text order by att.attname)
           from pg_attribute att
           where att.attrelid = con.conrelid
             and att.attnum = any (con.conkey)) = array['class_id', 'name']
  loop
    execute format('alter table public.class_subjects drop constraint %I', c);
  end loop;
end
$do$;

create unique index if not exists idx_class_subjects_current_name
  on public.class_subjects (class_id, name) where ended_at is null;

-- Subjects somebody left, was taken out of, or was refused. Somebody already
-- in a class is let into its new subjects without waiting for the CR, but
-- never into one of these: otherwise a student the CR took out of a subject
-- would ask again and be straight back in. Only the functions read it.
create table if not exists public.enrol_gone (
  subject_id uuid not null
               references public.class_subjects(id) on delete cascade,
  user_id    uuid not null,
  gone_at    timestamptz not null default now(),
  primary key (subject_id, user_id)
);

alter table public.enrol_gone enable row level security;
revoke all on public.enrol_gone from anon, authenticated;

commit;
