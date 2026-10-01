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
      where s.class_id = cls.id
    ), '[]'::jsonb)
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
  subject uuid;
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
    -- class would be enough to enrol in any subject of any other.
    if exists (
      select 1 from public.class_subjects
      where id = subject and class_id = cls.id
    ) then
      insert into public.enrollments (subject_id, user_id)
      values (subject, auth.uid())
      on conflict (subject_id, user_id) do nothing;
      asked := asked + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'class_id', cls.id, 'class_name', cls.name, 'asked', asked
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
create or replace function public.my_classes()
returns jsonb language sql security definer stable
set search_path = public as $fn$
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
          where sl.subject_id = s.id
        ), '[]'::jsonb)
      )
      order by c.name, s.name
    ),
    '[]'::jsonb
  )
  from public.enrollments e
  join public.class_subjects s on s.id = e.subject_id
  join public.classes c on c.id = s.class_id
  where e.user_id = auth.uid();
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
revoke all on function public.my_classes() from public;

grant execute on function public.set_my_name(text) to authenticated;
grant execute on function public.request_cr(text, text, text, text, text, text, text) to authenticated;
grant execute on function public.my_cr_status() to authenticated;
grant execute on function public.create_class(text, text, text) to authenticated;
grant execute on function public.class_by_code(text) to authenticated;
grant execute on function public.enrol(text, uuid[], text) to authenticated;
grant execute on function public.my_classes() to authenticated;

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
