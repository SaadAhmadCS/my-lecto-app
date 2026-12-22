-- What the app calls. Run after class_rules.sql.
--
-- Five things happen that no row-level policy can express on its own, because
-- each one spans several tables or has to be allowed to read something the
-- caller cannot:
--
--   request_cr    ask to be verified, replacing your own earlier ask
--   create_class  make a class, but only if the admin agreed
--   class_by_code look up a class from its code, before you are in it
--   enrol         ask for a set of subjects in one go
--   my_classes    everything this phone needs to fill itself in
--   start_next_term, reopen_subject, enrol_more   moving on a semester
--
-- All of them are SECURITY DEFINER and all of them re-check who is asking.
-- The app is not trusted; it is only the thing that asks.

begin;

-- ---------------------------------------------------------------------------
-- Your name
-- ---------------------------------------------------------------------------

create or replace function public.set_my_name(p_name text)
returns void language plpgsql security definer
set search_path = public as $fn$
declare
  name text := left(trim(coalesce(p_name, '')), 40);
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  if name = '' then
    raise exception 'a name is needed so your classmates know whose notes they are reading';
  end if;

  insert into public.profiles (user_id, display_name)
  values (auth.uid(), name)
  on conflict (user_id) do update set display_name = excluded.display_name;
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Becoming a CR
-- ---------------------------------------------------------------------------

create or replace function public.request_cr(
  p_full_name    text,
  p_roll_no      text,
  p_university   text,
  p_department   text,
  p_section_name text,
  p_contact      text,
  p_vouched_by   text default null
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  req public.cr_requests%rowtype;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;

  if coalesce(trim(p_full_name), '') = ''
     or coalesce(trim(p_roll_no), '') = ''
     or coalesce(trim(p_section_name), '') = ''
     or coalesce(trim(p_contact), '') = '' then
    raise exception 'name, roll number, section and a contact are all needed';
  end if;

  -- Already approved and still holding it: nothing to ask for.
  if exists (
    select 1 from public.cr_requests
    where user_id = auth.uid() and status = 'approved'
  ) then
    raise exception 'you are already verified';
  end if;

  -- Asking again replaces the open ask rather than queueing a second one.
  delete from public.cr_requests
   where user_id = auth.uid() and status = 'pending';

  insert into public.cr_requests (
    user_id, full_name, roll_no, university, department, section_name,
    contact, vouched_by
  ) values (
    auth.uid(),
    left(trim(p_full_name), 60),
    left(trim(p_roll_no), 30),
    left(trim(coalesce(p_university, '')), 80),
    left(trim(coalesce(p_department, '')), 80),
    left(trim(p_section_name), 30),
    left(trim(p_contact), 60),
    left(trim(coalesce(p_vouched_by, '')), 200)
  )
  returning * into req;

  -- The name they gave is the name the class will see.
  perform public.set_my_name(p_full_name);

  return jsonb_build_object(
    'id', req.id, 'status', req.status, 'created_at', req.created_at
  );
end;
$fn$;

-- Where a would-be CR stands, and whether they may make a class yet.
create or replace function public.my_cr_status()
returns jsonb language sql security definer stable
set search_path = public as $fn$
  select coalesce(
    (select jsonb_build_object(
       'status',      r.status,
       'asked_at',    r.created_at,
       'decided_at',  r.decided_at,
       'note',        r.decided_note,
       'section',     r.section_name,
       -- One class per verification, so a verified CR who has already made
       -- their class is not offered the form again.
       'has_class',   exists (
                        select 1 from public.classes c
                        where c.created_by = auth.uid()
                      )
     )
     from public.cr_requests r
     where r.user_id = auth.uid()
     order by r.created_at desc
     limit 1),
    jsonb_build_object('status', 'none', 'has_class', false)
  );
$fn$;

-- ---------------------------------------------------------------------------
-- Making a class
-- ---------------------------------------------------------------------------

-- Six characters, no 0/O/1/I/5/S: a code is read aloud and typed by forty
-- people, and the characters people confuse are the ones that cost a CR an
-- afternoon of "it says invalid".
create or replace function public.new_join_code()
returns text language plpgsql
set search_path = public as $fn$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRTUVWXYZ2346789';
  code text;
  i int;
begin
  loop
    code := '';
    for i in 1..6 loop
      code := code || substr(
        alphabet, 1 + floor(random() * length(alphabet))::int, 1
      );
    end loop;
    exit when not exists (
      select 1 from public.classes where join_code = code
    );
  end loop;
  return code;
end;
$fn$;

create or replace function public.create_class(
  p_name       text,
  p_university text default null,
  p_department text default null
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  req  public.cr_requests%rowtype;
  cls  public.classes%rowtype;
  name text := left(trim(coalesce(p_name, '')), 40);
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  if name = '' then
    raise exception 'the class needs a name, like BCS-6A';
  end if;

  select * into req from public.cr_requests
   where user_id = auth.uid() and status = 'approved'
   order by decided_at desc limit 1;

  if not found then
    raise exception 'a class can only be created by a verified CR';
  end if;

  -- One class per verification. A CR who needs a second one asks again, which
  -- puts it back in front of the admin -- that is the point of verifying.
  if exists (select 1 from public.classes where created_by = auth.uid()) then
    raise exception 'you have already created a class';
  end if;

  insert into public.classes (
    name, university, department, join_code, created_by
  ) values (
    name,
    coalesce(nullif(trim(coalesce(p_university, '')), ''), req.university),
    coalesce(nullif(trim(coalesce(p_department, '')), ''), req.department),
    public.new_join_code(),
    auth.uid()
  )
  returning * into cls;

  insert into public.class_crs (class_id, user_id)
  values (cls.id, auth.uid());

  return jsonb_build_object(
    'id', cls.id, 'name', cls.name, 'join_code', cls.join_code
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Joining
-- ---------------------------------------------------------------------------

-- Am I already in this class: let into one of its subjects, this semester or
-- an earlier one, or one of its CRs?
create or replace function public.in_class(p_class uuid)
returns boolean language sql security definer stable
set search_path = public as $fn$
  select public.is_cr(p_class) or exists (
    select 1
    from public.enrollments e
    join public.class_subjects s on s.id = e.subject_id
    where s.class_id = p_class
      and e.user_id = auth.uid()
      and e.status = 'approved'
  );
$fn$;

-- How an ask for a subject is answered. Somebody already in its class is let
-- straight in, so fifty people do not queue for one CR at the start of every
-- semester. Not into a subject they left, were taken out of or were refused:
-- that one is the CR's to decide again.
create or replace function public.welcome(p_subject uuid)
returns text language sql security definer stable
set search_path = public as $fn$
  select case
           when public.in_class(s.class_id)
            and not exists (
              select 1 from public.enrol_gone g
              where g.subject_id = s.id and g.user_id = auth.uid()
            )
           then 'approved'
           else 'pending'
         end
  from public.class_subjects s
  where s.id = p_subject;
$fn$;

-- What a student sees after typing the code, before they are in anything.
--
-- SECURITY DEFINER because they are not in the class yet, so no policy would
-- let them read it. Gated on knowing the code, which is the whole mechanism:
-- the code is what the CR hands out, and there is no way to list classes.
create or replace function public.class_by_code(p_code text)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  cls  public.classes%rowtype;
  code text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;

  select * into cls from public.classes where join_code = code;
  if not found then
    raise exception 'that code does not match any class';
  end if;

  return jsonb_build_object(
    'id',         cls.id,
    'name',       cls.name,
    'university', cls.university,
    'department', cls.department,
    'subjects', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',      s.id,
                 'name',    s.name,
                 'teacher', s.teacher,
                 'color',   s.color,
                 'is_lab',  s.is_lab,
                 -- So the screen can show "asked" or "in" beside a subject
                 -- they already picked, instead of offering it again.
                 'status',  (select e.status from public.enrollments e
                             where e.subject_id = s.id
                               and e.user_id = auth.uid())
               )
               order by s.name
             )
      from public.class_subjects s
      where s.class_id = cls.id and s.ended_at is null
    ), '[]'::jsonb),
    -- Already in it, so whatever they pick now lets them straight in.
    'member', public.in_class(cls.id)
  );
end;
$fn$;

-- Ask for a set of subjects in one go.
--
-- One call rather than one per subject: a student ticks six boxes and presses
-- a button once, and six separate requests is six chances to half-succeed on
-- a bus with no signal.
create or replace function public.enrol(
  p_code     text,
  p_subjects uuid[],
  p_name     text
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  cls     public.classes%rowtype;
  code    text := upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
  asked   int := 0;
  let_in  int := 0;
  subject uuid;
  answer  text;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  if p_subjects is null or array_length(p_subjects, 1) is null then
    raise exception 'pick at least one subject you take';
  end if;

  select * into cls from public.classes where join_code = code;
  if not found then
    raise exception 'that code does not match any class';
  end if;

  perform public.set_my_name(p_name);

  foreach subject in array p_subjects loop
    -- Every id is checked against this class. Otherwise the code for one
    -- class would be enough to enrol in any subject of any other. And only a
    -- subject still running: an ended one is read, not joined.
    if exists (
      select 1 from public.class_subjects
      where id = subject and class_id = cls.id and ended_at is null
    ) then
      answer := public.welcome(subject);
      insert into public.enrollments (subject_id, user_id, status, decided_at)
      values (subject, auth.uid(), answer,
              case when answer = 'approved' then now() end)
      on conflict (subject_id, user_id) do update
        set status = 'approved', decided_at = now()
        where public.enrollments.status = 'pending'
          and excluded.status = 'approved';
      asked := asked + 1;
      if answer = 'approved' then
        let_in := let_in + 1;
      end if;
    end if;
  end loop;

  return jsonb_build_object(
    'class_id', cls.id, 'class_name', cls.name,
    'asked', asked, 'let_in', let_in
  );
end;
$fn$;

-- ---------------------------------------------------------------------------
-- Everything this phone needs
-- ---------------------------------------------------------------------------

-- One call that returns the student's whole class life: each subject they are
-- approved for, who teaches it, when it meets and where.
--
-- One call because this runs at every launch, often on a phone with one bar
-- in a concrete lecture theatre. Six subjects as six round trips is six
-- chances to half-finish.
--
-- Version 2 (Lecto 1.3.4 and later) also sends the subjects of their classes
-- they have not joined yet, so the phone can offer them: that is how a new
-- semester's subjects reach a class. Version 1 is the plain list the phones
-- before it read. Both mark an ended subject, which has no times.
drop function if exists public.my_classes();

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

-- ---------------------------------------------------------------------------
-- Only signed-in callers, and nothing to anonymous visitors
-- ---------------------------------------------------------------------------

revoke all on function public.set_my_name(text) from public;
revoke all on function public.request_cr(text, text, text, text, text, text, text) from public;
revoke all on function public.my_cr_status() from public;
revoke all on function public.new_join_code() from public;
revoke all on function public.create_class(text, text, text) from public;
revoke all on function public.class_by_code(text) from public;
revoke all on function public.enrol(text, uuid[], text) from public;
revoke all on function public.my_classes(int) from public;

grant execute on function public.set_my_name(text) to authenticated;
grant execute on function public.request_cr(text, text, text, text, text, text, text) to authenticated;
grant execute on function public.my_cr_status() to authenticated;
grant execute on function public.create_class(text, text, text) to authenticated;
grant execute on function public.class_by_code(text) to authenticated;
grant execute on function public.enrol(text, uuid[], text) to authenticated;
grant execute on function public.my_classes(int) to authenticated;

-- ---------------------------------------------------------------------------
-- Semesters
-- ---------------------------------------------------------------------------
--
-- The CR moves the class on with "Start next semester" in Manage class. The
-- subjects running now end: their lectures and announcements stay, phones
-- file them away under the name the class had, and their timetable stops.
-- The class takes its new name, and the CR adds the new subjects. Everybody
-- already in the class is offered those on their phone and let straight in.

-- Who left what. A delete is noted unless the subject itself is going, which
-- is a cascade from deleting it or its class, and being let in clears it.
create or replace function public.enrol_note_gone()
returns trigger language plpgsql security definer
set search_path = public as $fn$
begin
  if tg_op = 'DELETE' then
    if exists (select 1 from public.class_subjects where id = old.subject_id) then
      insert into public.enrol_gone (subject_id, user_id)
      values (old.subject_id, old.user_id)
      on conflict (subject_id, user_id) do update set gone_at = now();
    end if;
    return old;
  end if;
  if new.status = 'approved' then
    delete from public.enrol_gone
    where subject_id = new.subject_id and user_id = new.user_id;
  end if;
  return new;
end;
$fn$;

drop trigger if exists enrollments_gone on public.enrollments;
create trigger enrollments_gone
  after delete on public.enrollments
  for each row execute function public.enrol_note_gone();

drop trigger if exists enrollments_back on public.enrollments;
create trigger enrollments_back
  after insert or update of status on public.enrollments
  for each row execute function public.enrol_note_gone();

-- End the semester and rename the class. Returns what it did.
--
-- [p_ended_as] is what the ending subjects are filed under on every phone;
-- the class's name until now unless the CR says otherwise. The join code
-- stays the same, so the code the class already has still works.
create or replace function public.start_next_term(
  p_class    uuid,
  p_name     text,
  p_ended_as text default null
)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  cls      public.classes%rowtype;
  new_name text := left(btrim(coalesce(p_name, '')), 40);
  label    text;
  ended    int;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  select * into cls from public.classes where id = p_class for update;
  if not found then
    raise exception 'that class is not there any more';
  end if;
  if not (public.is_cr(p_class) or public.is_admin()) then
    raise exception 'only a CR of this class can start its next semester';
  end if;
  if new_name = '' then
    raise exception 'the class needs its new name, like BCS-7A';
  end if;
  label := left(coalesce(nullif(btrim(coalesce(p_ended_as, '')), ''), cls.name), 40);

  -- The times are kept with the subject, so bringing it back brings them.
  update public.class_subjects s
     set ended_at    = now(),
         ended_as    = label,
         ended_slots = coalesce((
           select jsonb_agg(
                    jsonb_build_object(
                      'weekday', sl.weekday,
                      'start',   sl.start_minute,
                      'end',     sl.end_minute,
                      'room',    sl.room
                    ) order by sl.weekday, sl.start_minute
                  )
           from public.subject_slots sl where sl.subject_id = s.id
         ), '[]'::jsonb)
   where s.class_id = p_class and s.ended_at is null;
  get diagnostics ended = row_count;

  delete from public.subject_slots sl
   using public.class_subjects s
   where sl.subject_id = s.id
     and s.class_id = p_class
     and s.ended_at is not null;

  -- Nobody is going to be let into a subject that has finished.
  delete from public.enrollments e
   using public.class_subjects s
   where e.subject_id = s.id
     and s.class_id = p_class
     and s.ended_at is not null
     and e.status = 'pending';

  update public.classes set name = new_name where id = p_class;

  return jsonb_build_object(
    'ok', true, 'name', new_name, 'ended', ended, 'ended_as', label
  );
end;
$fn$;

-- Bring back a subject ended by mistake, with its timetable.
create or replace function public.reopen_subject(p_subject uuid)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  sub   public.class_subjects%rowtype;
  slots int := 0;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  select * into sub from public.class_subjects where id = p_subject for update;
  if not found then
    raise exception 'that subject is not there any more';
  end if;
  if not (public.is_cr(sub.class_id) or public.is_admin()) then
    raise exception 'only a CR of this class can bring a subject back';
  end if;
  if sub.ended_at is null then
    return jsonb_build_object('ok', true, 'slots', 0);
  end if;
  if exists (
    select 1 from public.class_subjects
    where class_id = sub.class_id and ended_at is null and name = sub.name
  ) then
    raise exception 'this semester already has a subject called %. Rename one of them first', sub.name;
  end if;

  update public.class_subjects
     set ended_at = null, ended_as = null, ended_slots = null
   where id = sub.id;

  insert into public.subject_slots (subject_id, weekday, start_minute, end_minute, room)
  select sub.id,
         (x->>'weekday')::int,
         (x->>'start')::int,
         (x->>'end')::int,
         nullif(btrim(coalesce(x->>'room', '')), '')
  from jsonb_array_elements(coalesce(sub.ended_slots, '[]'::jsonb)) x
  where (x->>'weekday')::int between 1 and 7
    and (x->>'start')::int >= 0
    and (x->>'end')::int <= 1440
    and (x->>'end')::int > (x->>'start')::int;
  get diagnostics slots = row_count;

  return jsonb_build_object('ok', true, 'slots', slots);
end;
$fn$;

-- Join more subjects of a class you are already in, from the phone's "pick
-- yours" card. No code: being in the class is what the code would prove.
create or replace function public.enrol_more(p_subjects uuid[])
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  subject uuid;
  cls     uuid;
  answer  text;
  asked   int := 0;
  let_in  int := 0;
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;

  foreach subject in array coalesce(p_subjects, '{}'::uuid[]) loop
    select class_id into cls
    from public.class_subjects
    where id = subject and ended_at is null;
    -- Only a class you are in. Anybody else joins with the code, and the CR
    -- decides.
    if cls is null or not public.in_class(cls) then
      continue;
    end if;

    answer := public.welcome(subject);
    insert into public.enrollments (subject_id, user_id, status, decided_at)
    values (subject, auth.uid(), answer,
            case when answer = 'approved' then now() end)
    on conflict (subject_id, user_id) do update
      set status = 'approved', decided_at = now()
      where public.enrollments.status = 'pending'
        and excluded.status = 'approved';
    asked := asked + 1;
    if answer = 'approved' then
      let_in := let_in + 1;
    end if;
  end loop;

  return jsonb_build_object('asked', asked, 'let_in', let_in);
end;
$fn$;

revoke all on function public.in_class(uuid) from public, anon, authenticated;
revoke all on function public.welcome(uuid) from public, anon, authenticated;
revoke all on function public.enrol_note_gone() from public, anon, authenticated;
revoke all on function public.start_next_term(uuid, text, text) from public;
revoke all on function public.reopen_subject(uuid) from public;
revoke all on function public.enrol_more(uuid[]) from public;

grant execute on function public.start_next_term(uuid, text, text) to authenticated;
grant execute on function public.reopen_subject(uuid) to authenticated;
grant execute on function public.enrol_more(uuid[]) to authenticated;



-- ---------------------------------------------------------------------------
-- Deleting your class account
-- ---------------------------------------------------------------------------
--
-- Settings → Privacy & data → Delete my class account. Google Play requires
-- it of any app where an account can be made, and joining a class makes one.
--
-- Gone: the name, every enrolment, CR rights, CR requests, thanks given, the
-- phone's notification address, and the sign-in itself. Kept, without the
-- name: lectures and announcements already shared, because forty classmates
-- rely on them; they now read "A former classmate". Phones that already have
-- them keep them as they are.
--
-- Refused for the only CR of a class other people are in: nobody would be
-- left to let anybody in. The message says what to do instead.
create or replace function public.delete_my_class_account()
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  me   uuid := auth.uid();
  sole text;
  gone boolean := false;
begin
  if me is null then
    raise exception 'Not signed in';
  end if;

  select c.name into sole
  from public.class_crs cc
  join public.classes c on c.id = cc.class_id
  where cc.user_id = me
    and not exists (
      select 1 from public.class_crs other
      where other.class_id = cc.class_id and other.user_id <> me)
    and exists (
      select 1 from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      where s.class_id = cc.class_id and e.user_id <> me)
  limit 1;
  if sole is not null then
    raise exception 'You are the only CR of %. Make someone else a CR first, or ask the admin to delete the class, then delete your account', sole;
  end if;

  update public.lecture_posts set author_name = 'A former classmate'
    where author_id = me;
  update public.class_posts set author_name = 'A former classmate'
    where author_id = me;
  delete from public.lecture_thanks where user_id = me;
  delete from public.device_tokens  where user_id = me;
  delete from public.cr_requests    where user_id = me;
  delete from public.enrollments    where user_id = me;
  delete from public.class_crs      where user_id = me;
  delete from public.profiles       where user_id = me;
  -- After the enrolments: deleting those noted each one here.
  delete from public.enrol_gone     where user_id = me;

  -- The sign-in itself. If this database will not allow it, everything that
  -- said who they were is already gone, and an empty anonymous sign-in with
  -- nothing attached is not a person.
  begin
    delete from auth.users where id = me;
    gone := true;
  exception when others then
    gone := false;
  end;

  return jsonb_build_object('ok', true, 'sign_in_removed', gone);
end;
$fn$;

revoke all on function public.delete_my_class_account() from public;
grant execute on function public.delete_my_class_account() to authenticated;

commit;

-- ---------------------------------------------------------------------------
-- Make yourself the admin
-- ---------------------------------------------------------------------------
-- Run this once you know your own user id. The app prints it in Settings ->
-- Privacy, or: select id, created_at from auth.users order by created_at;
--
--   insert into public.admins (user_id, note)
--   values ('<your-uuid>', 'Saad')
--   on conflict (user_id) do nothing;
