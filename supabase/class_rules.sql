-- Who can see and change what. Run after class_system.sql.
--
-- The rule behind every policy below: a student sees their own subjects and
-- nothing else, a CR sees and runs their own class, and the admin sees
-- everything. Nobody can enumerate the app -- not the classes, not the
-- students, not the phones.
--
-- All helpers are SECURITY DEFINER so that a policy on a table can ask about
-- rows the asker is not allowed to read directly. Without that, "may I read
-- this subject?" would itself need permission to read enrolments, and the
-- policies would recurse.

begin;

-- ---------------------------------------------------------------------------
-- The questions every policy asks
-- ---------------------------------------------------------------------------

-- Am I a CR of this class?
create or replace function public.is_cr(p_class uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (
    select 1 from public.class_crs
    where class_id = p_class and user_id = auth.uid()
  );
$fn$;

-- Am I a CR of the class this subject belongs to?
create or replace function public.is_cr_of_subject(p_subject uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (
    select 1
    from public.class_subjects s
    join public.class_crs c on c.class_id = s.class_id
    where s.id = p_subject and c.user_id = auth.uid()
  );
$fn$;

-- Am I approved for this subject? This is the one that gates lecture notes
-- and announcements, so it must mean approved and nothing looser.
create or replace function public.takes_subject(p_subject uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (
    select 1 from public.enrollments
    where subject_id = p_subject
      and user_id = auth.uid()
      and status = 'approved'
  );
$fn$;

-- Do I have anything at all to do with this class -- approved, or still
-- waiting? Used only to let somebody see the class's name and subject list
-- while they wait, so the app can say what they are waiting for.
create or replace function public.knows_class(p_class uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (
    select 1
    from public.enrollments e
    join public.class_subjects s on s.id = e.subject_id
    where s.class_id = p_class and e.user_id = auth.uid()
  );
$fn$;

-- Am I a recorder for this subject?
create or replace function public.is_recorder_of(p_subject uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select exists (
    select 1 from public.enrollments
    where subject_id = p_subject
      and user_id = auth.uid()
      and status = 'approved'
      and is_recorder
  );
$fn$;

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------

alter table public.profiles enable row level security;

-- Your own row, and the name of anybody you share a subject with -- that is
-- what puts "notes by Ahmed" on a lecture. Not the whole table.
drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles
  for select to authenticated using (
    user_id = auth.uid()
    or public.is_admin()
    or exists (
      select 1
      from public.enrollments mine
      join public.enrollments theirs on theirs.subject_id = mine.subject_id
      where mine.user_id = auth.uid()
        and mine.status = 'approved'
        and theirs.user_id = public.profiles.user_id
    )
  );

drop policy if exists profiles_write on public.profiles;
create policy profiles_write on public.profiles
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles
  for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- admins
-- ---------------------------------------------------------------------------
--
-- RLS on with no policy for anyone but an admin: the list of who runs the app
-- is not something a student needs, and is_admin() is SECURITY DEFINER so it
-- keeps working regardless.

alter table public.admins enable row level security;

drop policy if exists admins_read on public.admins;
create policy admins_read on public.admins
  for select to authenticated using (public.is_admin());

-- ---------------------------------------------------------------------------
-- cr_requests
-- ---------------------------------------------------------------------------

alter table public.cr_requests enable row level security;

-- You see your own request, so the app can tell you it is still waiting.
-- The admin sees all of them. Nobody sees anybody else's -- these carry a
-- roll number and a phone number.
drop policy if exists cr_requests_read on public.cr_requests;
create policy cr_requests_read on public.cr_requests
  for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists cr_requests_insert on public.cr_requests;
create policy cr_requests_insert on public.cr_requests
  for insert to authenticated
  with check (user_id = auth.uid() and status = 'pending');

-- Only the admin decides. A requester may withdraw by deleting, but cannot
-- edit a request into an approved one.
drop policy if exists cr_requests_decide on public.cr_requests;
create policy cr_requests_decide on public.cr_requests
  for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists cr_requests_withdraw on public.cr_requests;
create policy cr_requests_withdraw on public.cr_requests
  for delete to authenticated
  using ((user_id = auth.uid() and status = 'pending') or public.is_admin());

-- ---------------------------------------------------------------------------
-- classes
-- ---------------------------------------------------------------------------

alter table public.classes enable row level security;

-- A class is visible to its CRs, to anybody enrolled or waiting in it, and to
-- the admin. Note what is missing: there is no way to list classes, so the
-- join code is the only way in and cannot be guessed at scale.
drop policy if exists classes_read on public.classes;
create policy classes_read on public.classes
  for select to authenticated using (
    public.is_cr(id) or public.knows_class(id) or public.is_admin()
  );

-- Created only through create_class(), which checks the admin approved them.
-- No insert policy at all, so a direct insert is refused.
drop policy if exists classes_update on public.classes;
create policy classes_update on public.classes
  for update to authenticated
  using (public.is_cr(id) or public.is_admin())
  with check (public.is_cr(id) or public.is_admin());

drop policy if exists classes_delete on public.classes;
create policy classes_delete on public.classes
  for delete to authenticated using (public.is_admin());

-- ---------------------------------------------------------------------------
-- class_crs
-- ---------------------------------------------------------------------------

alter table public.class_crs enable row level security;

drop policy if exists class_crs_read on public.class_crs;
create policy class_crs_read on public.class_crs
  for select to authenticated using (
    public.is_cr(class_id) or public.knows_class(class_id) or public.is_admin()
  );

-- A CR can name another CR -- that is how the second one is appointed without
-- the admin being involved in every class.
drop policy if exists class_crs_write on public.class_crs;
create policy class_crs_write on public.class_crs
  for insert to authenticated
  with check (public.is_cr(class_id) or public.is_admin());

drop policy if exists class_crs_remove on public.class_crs;
create policy class_crs_remove on public.class_crs
  for delete to authenticated
  using (public.is_cr(class_id) or public.is_admin());

-- ---------------------------------------------------------------------------
-- class_subjects and subject_slots
-- ---------------------------------------------------------------------------

alter table public.class_subjects enable row level security;

-- Readable by the class, including somebody still waiting: they have to see
-- the subject list to tick the ones they take, and to be told which of their
-- ticks has been approved.
drop policy if exists subjects_read on public.class_subjects;
create policy subjects_read on public.class_subjects
  for select to authenticated using (
    public.is_cr(class_id) or public.knows_class(class_id) or public.is_admin()
  );

drop policy if exists subjects_write on public.class_subjects;
create policy subjects_write on public.class_subjects
  for all to authenticated
  using (public.is_cr(class_id) or public.is_admin())
  with check (public.is_cr(class_id) or public.is_admin());

alter table public.subject_slots enable row level security;

-- The timetable is the main thing the class gives a student, so anybody who
-- takes the subject reads it.
drop policy if exists slots_read on public.subject_slots;
create policy slots_read on public.subject_slots
  for select to authenticated using (
    public.takes_subject(subject_id)
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

drop policy if exists slots_write on public.subject_slots;
create policy slots_write on public.subject_slots
  for all to authenticated
  using (public.is_cr_of_subject(subject_id) or public.is_admin())
  with check (public.is_cr_of_subject(subject_id) or public.is_admin());

-- ---------------------------------------------------------------------------
-- enrollments
-- ---------------------------------------------------------------------------

alter table public.enrollments enable row level security;

-- Your own rows; everybody's rows if you are the CR of that subject, which is
-- what the approval list is. A classmate cannot read the roster.
drop policy if exists enrollments_read on public.enrollments;
create policy enrollments_read on public.enrollments
  for select to authenticated using (
    user_id = auth.uid()
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

-- You ask for yourself, and you can only ask -- `status` is forced to pending
-- here, so nobody enrols themselves by writing 'approved'.
drop policy if exists enrollments_ask on public.enrollments;
create policy enrollments_ask on public.enrollments
  for insert to authenticated
  with check (
    user_id = auth.uid() and status = 'pending' and is_recorder = false
  );

-- Approving, and naming a recorder, is the CR's.
drop policy if exists enrollments_decide on public.enrollments;
create policy enrollments_decide on public.enrollments
  for update to authenticated
  using (public.is_cr_of_subject(subject_id) or public.is_admin())
  with check (public.is_cr_of_subject(subject_id) or public.is_admin());

-- A student can drop a subject; a CR can remove somebody from one.
drop policy if exists enrollments_drop on public.enrollments;
create policy enrollments_drop on public.enrollments
  for delete to authenticated using (
    user_id = auth.uid()
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

-- ---------------------------------------------------------------------------
-- lecture_posts and thanks
-- ---------------------------------------------------------------------------

alter table public.lecture_posts enable row level security;

drop policy if exists lectures_read on public.lecture_posts;
create policy lectures_read on public.lecture_posts
  for select to authenticated using (
    public.takes_subject(subject_id)
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

-- Anybody approved for the subject may publish, not only a named recorder:
-- the recorders are who the class is counting on, not a monopoly. If the two
-- named recorders both miss Wednesday, a third student should be able to
-- step in rather than the class going without.
drop policy if exists lectures_write on public.lecture_posts;
create policy lectures_write on public.lecture_posts
  for insert to authenticated
  with check (public.takes_subject(subject_id) and author_id = auth.uid());

-- Your own, to correct a bad paste. A CR can take down anything in their
-- class.
drop policy if exists lectures_update on public.lecture_posts;
create policy lectures_update on public.lecture_posts
  for update to authenticated
  using (author_id = auth.uid() or public.is_cr_of_subject(subject_id))
  with check (author_id = auth.uid() or public.is_cr_of_subject(subject_id));

drop policy if exists lectures_delete on public.lecture_posts;
create policy lectures_delete on public.lecture_posts
  for delete to authenticated using (
    author_id = auth.uid()
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

alter table public.lecture_thanks enable row level security;

drop policy if exists thanks_read on public.lecture_thanks;
create policy thanks_read on public.lecture_thanks
  for select to authenticated using (user_id = auth.uid());

drop policy if exists thanks_give on public.lecture_thanks;
create policy thanks_give on public.lecture_thanks
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists thanks_take_back on public.lecture_thanks;
create policy thanks_take_back on public.lecture_thanks
  for delete to authenticated using (user_id = auth.uid());

-- The count on the post is kept by the database, so the number cannot be
-- edited by whoever wants a bigger one.
create or replace function public.recount_thanks()
returns trigger language plpgsql security definer
set search_path = public as $fn$
begin
  update public.lecture_posts p
     set thanks = (
       select count(*) from public.lecture_thanks t where t.post_id = p.id
     )
   where p.id = coalesce(new.post_id, old.post_id);
  return null;
end;
$fn$;

drop trigger if exists thanks_recount on public.lecture_thanks;
create trigger thanks_recount
  after insert or delete on public.lecture_thanks
  for each row execute function public.recount_thanks();

-- ---------------------------------------------------------------------------
-- class_posts
-- ---------------------------------------------------------------------------

alter table public.class_posts enable row level security;

drop policy if exists posts_read on public.class_posts;
create policy posts_read on public.class_posts
  for select to authenticated using (
    public.takes_subject(subject_id)
    or public.is_cr_of_subject(subject_id)
    or public.is_admin()
  );

-- Only a CR announces. This is the line that makes an announcement worth
-- trusting: a student cannot invent a deadline for forty people.
drop policy if exists posts_write on public.class_posts;
create policy posts_write on public.class_posts
  for insert to authenticated
  with check (public.is_cr_of_subject(subject_id) and author_id = auth.uid());

drop policy if exists posts_edit on public.class_posts;
create policy posts_edit on public.class_posts
  for update to authenticated
  using (public.is_cr_of_subject(subject_id))
  with check (public.is_cr_of_subject(subject_id));

drop policy if exists posts_delete on public.class_posts;
create policy posts_delete on public.class_posts
  for delete to authenticated
  using (public.is_cr_of_subject(subject_id) or public.is_admin());

-- ---------------------------------------------------------------------------
-- device_tokens
-- ---------------------------------------------------------------------------

alter table public.device_tokens enable row level security;

-- A phone registers itself and never reads the table: who is in the class and
-- how to reach them is not something a member needs. The Edge Function reads
-- it with the service role.
drop policy if exists tokens_write on public.device_tokens;
create policy tokens_write on public.device_tokens
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists tokens_update on public.device_tokens;
create policy tokens_update on public.device_tokens
  for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists tokens_delete on public.device_tokens;
create policy tokens_delete on public.device_tokens
  for delete to authenticated using (user_id = auth.uid());

commit;
