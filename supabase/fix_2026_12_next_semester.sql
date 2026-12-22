-- Lecto 1.3.4: semesters.
--
-- Run once in the Supabase SQL Editor, after fix_2026_12_transcripts_board_export.sql.
-- Safe to run again. Changes no lectures, announcements or people.
--
-- What it adds:
--   1. "Start next semester" for a CR (Manage class). The subjects running now
--      end instead of being deleted: their lectures and announcements stay,
--      phones file them away, the study site keeps them under "Past", and
--      their timetable stops. The class takes its new name, like BCS-7A.
--   2. A subject ended by mistake can be brought back, with its timetable.
--   3. Two subjects may share a name if only one of them is still running.
--   4. Somebody already in the class is let straight into its new subjects,
--      without waiting for the CR. Not into a subject they left, were taken
--      out of, or were refused: enrol_gone remembers those.
--   5. Phones from 1.3.4 are told which new subjects they can join.
--   6. The study site and the admin page show ended subjects as ended.
--
-- Phones on 1.3.3 and older keep working: an ended subject simply stops
-- having classes on their timetable, and they still join with the code.

begin;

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

revoke all on function public.my_classes(int) from public;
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

-- Deleting your class account also forgets which subjects they left.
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

create or replace function public.class_board(
  p_code text,
  p_days int default 45
)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  cls    public.classes%rowtype;
  cutoff timestamptz;
  code   text := upper(trim(coalesce(p_code, '')));
begin
  if length(code) < 6 then
    return jsonb_build_object('ok', false, 'why', 'short');
  end if;

  select * into cls from public.classes where upper(view_code) = code;
  if not found then
    return jsonb_build_object('ok', false, 'why', 'unknown');
  end if;

  cutoff := case
    when coalesce(p_days, 45) <= 0 then '-infinity'::timestamptz
    else now() - (least(greatest(p_days, 1), 400) || ' days')::interval
  end;

  return jsonb_build_object(
    'ok', true,
    'class', jsonb_build_object(
      'name',       cls.name,
      'university', cls.university,
      'department', cls.department
    ),

    'subjects', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',      s.id,
                 'name',    s.name,
                 'teacher', s.teacher,
                 'color',   s.color,
                 'is_lab',  s.is_lab,
                 -- Set once the CR has moved the class on: the page files
                 -- the subject away under it, with every lecture kept.
                 'ended_as', s.ended_as,
                 'ended_at', s.ended_at,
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
                 ), '[]'::jsonb)
               ) order by (s.ended_at is not null), s.ended_at desc, s.name
             )
      from public.class_subjects s where s.class_id = cls.id
    ), '[]'::jsonb),

    -- The notes themselves. No author id, no user id, nothing about who is
    -- enrolled: a name on a lecture, which is already what the class sees.
    'lectures', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',         l.id,
                 'subject_id', l.subject_id,
                 'date',       l.lecture_date,
                 'title',      l.title,
                 'author',     l.author_name,
                 'minutes',    l.minutes,
                 'thanks',     l.thanks,
                 'notes',      public.without_transcript(l.notes_markdown),
                 'at',         l.created_at
               ) order by l.lecture_date desc, l.created_at desc
             )
      from public.lecture_posts l
      join public.class_subjects s on s.id = l.subject_id
      where s.class_id = cls.id and l.created_at >= cutoff
    ), '[]'::jsonb),

    -- What the CR announced: assignments, quizzes, cancelled classes. These
    -- are what a student opens the site at eight in the morning to check.
    'posts', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'id',         p.id,
                 'subject_id', p.subject_id,
                 'kind',       p.kind,
                 'title',      p.title,
                 'body',       p.body,
                 'due',        p.due_at,
                 'author',     p.author_name,
                 'at',         p.created_at,
                 'edited_at',  p.edited_at
               ) order by p.created_at desc
             )
      from public.class_posts p
      join public.class_subjects s on s.id = p.subject_id
      where s.class_id = cls.id
        and (p.due_at is null or p.due_at > now() - interval '30 days')
        -- Announced long ago but still to come: a quiz set in week one for
        -- week nine used to drop off the page six weeks before it happened.
        and (p.created_at >= cutoff or p.due_at >= now())
    ), '[]'::jsonb),

    -- So the page can offer "load the whole term" honestly, with a number.
    'older', (
      select count(*)
      from public.lecture_posts l
      join public.class_subjects s on s.id = l.subject_id
      where s.class_id = cls.id and l.created_at < cutoff
    ),
    'now', now()
  );
end;
$fn$;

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

commit;

-- So the app's server sees the new functions straight away.
notify pgrst, 'reload schema';
