-- The study site: a class, read-only, on any laptop, with one code.
--
-- Run after admin_api.sql. Safe to run twice.
--
-- Why it exists: using a phone in a lecture looks like not paying attention,
-- and in a lab you are sitting at a PC anyway. So a student types one code
-- into a web page and gets the timetable, the published lecture notes, the
-- assignments, the quizzes and the deadlines -- the same things their phone
-- shows, read out of the same markdown by the same parser, compiled to
-- JavaScript rather than rewritten.
--
-- What this deliberately is not:
--
--   * It is not a login. There are no accounts, no settings and no way to
--     change anything. A code in, a class out.
--   * It is not the join code. A separate code means the thing that lets
--     somebody read the notes and the thing that lets somebody ask to join
--     the class can be changed independently, and a view code pasted into
--     the wrong group chat does not have to cost you the class's enrolment.
--   * It is not a student's own phone. Private recordings and the notes
--     somebody made for themselves are not here and are not uploaded. Only
--     what the class published is.

begin;

-- ---------------------------------------------------------------------------
-- The code
-- ---------------------------------------------------------------------------

alter table public.classes add column if not exists view_code text;

-- Eight characters rather than the join code's six. The join code is read out
-- in a room and typed once; this one sits in a browser's address history and
-- is the only thing standing between a stranger and a term of notes, so it is
-- worth the extra two. Same alphabet: no O/0, no I/1/5/S confusion.
create or replace function public.new_view_code()
returns text language plpgsql
set search_path = public as $fn$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRTUVWXYZ2346789';
  code text;
  i int;
begin
  loop
    code := '';
    for i in 1..8 loop
      code := code || substr(
        alphabet, 1 + floor(random() * length(alphabet))::int, 1
      );
    end loop;
    exit when not exists (
      select 1 from public.classes where view_code = code
    );
  end loop;
  return code;
end;
$fn$;

-- Every class that already exists gets one, so the site works the moment it
-- is uploaded rather than after somebody remembers to press a button.
update public.classes set view_code = public.new_view_code()
where view_code is null;

-- And every class made from now on, including by a CR the admin verifies next
-- month. create_class() in class_api.sql knows nothing about this column and
-- should not have to: a default means there is no path that produces a class
-- the study site cannot open, which is the kind of gap nobody finds until a
-- second CR is standing in front of their section with a code that does
-- nothing.
alter table public.classes alter column view_code set default public.new_view_code();

create unique index if not exists idx_classes_view_code
  on public.classes (view_code);

-- ---------------------------------------------------------------------------
-- Keeping the transcript off the web
-- ---------------------------------------------------------------------------
--
-- A transcript is the one part of a lecture that reads like a recording of a
-- room: asides, names, somebody's question, whatever the teacher said about
-- another section. In the app it reaches people the CR approved into that
-- subject. The study site is open to anybody holding eight characters, which
-- is a weaker thing, so the transcript is cut out of what the site is sent --
-- not hidden by the page, removed before it leaves the database.
--
-- Matching is loose on purpose: copying a reply out of the Gemini or Claude
-- app strips the markers, so the heading arrives as "## Transcript", or
-- "**Transcript**", or a bare line reading "Transcript:".
create or replace function public.without_transcript(p_markdown text)
returns text language plpgsql immutable
set search_path = public as $fn$
-- The app's rule (NotesParser.withoutTranscript): any heading with
-- "transcript" in it starts the transcript ("## Transcript", "**Full
-- transcript**", "Transcript:"), and it runs to the next heading that names a
-- section Lecto knows. It used to match only a heading that was exactly
-- "Transcript", so "## Full transcript" reached the study site. An unknown
-- heading inside it ("Part 2", a speaker) does not end it: cutting a little
-- too much keeps a teacher's words off the site; too little does not.
declare
  marked constant text :=
    '^[[:space:]]{0,3}(#{1,6}[[:space:]]+(.+)|[*][*]([^*]+)[*][*])[[:space:]]*:?[[:space:]]*$';
  known constant text :=
    '(summary|overview|concept|glossary|task|assignment|homework|quiz|exam|'
    || 'test|hint|important|study guide|lecture notes|deadline|date|announcement)';
  line    text;
  m       text[];
  name    text;
  bare    text;
  kept    text[] := '{}';
  cutting boolean := false;
begin
  if p_markdown is null then
    return null;
  end if;
  foreach line in array string_to_array(replace(p_markdown, E'\r', ''), E'\n') loop
    m := regexp_match(line, marked);
    name := null;
    if m is not null then
      name := coalesce(m[2], m[3]);
    else
      -- A heading a chat app stripped the markers from: a short line of at
      -- most six words, no bullet, not a sentence.
      bare := btrim(line);
      if length(bare) between 1 and 60
         and bare !~ '[.]$'
         and bare !~ '^[-*+•][[:space:]]'
         and array_length(regexp_split_to_array(bare, '[[:space:]]+'), 1) <= 6 then
        name := bare;
      end if;
    end if;
    if name is not null then
      name := lower(regexp_replace(name, '[^A-Za-z0-9 ]', ' ', 'g'));
      if name ~ 'transcript' then
        cutting := true;
      elsif cutting and m is not null and name ~ known then
        cutting := false;
      end if;
    end if;
    if not cutting then
      kept := kept || line;
    end if;
  end loop;
  return rtrim(array_to_string(kept, E'\n'), E' \n');
end;
$fn$;

-- Kept off the server, not only off the page. App versions before 1.3.3 sent
-- the whole paste when a lecture was shared, transcript and all, and the
-- class's phones received it. Whatever version shares it, it is cut here.
-- Runs as the database: students share lectures, and without_transcript()
-- is not theirs to call. Without this every share was refused.
create or replace function public.lecture_posts_no_transcript()
returns trigger language plpgsql security definer
set search_path = public as $fn$
begin
  new.notes_markdown := public.without_transcript(new.notes_markdown);
  return new;
end;
$fn$;

drop trigger if exists lecture_posts_no_transcript on public.lecture_posts;
create trigger lecture_posts_no_transcript
  before insert or update of notes_markdown on public.lecture_posts
  for each row execute function public.lecture_posts_no_transcript();

-- ---------------------------------------------------------------------------
-- The board
-- ---------------------------------------------------------------------------
--
-- Everything the page needs, in one call, because a lab PC on a bad
-- connection should wait once rather than six times.
--
-- p_days limits how far back the lecture notes go. The default is a term's
-- worth of recent work; 0 means everything, which the page asks for when
-- somebody opens the study guides to revise.
--
-- A wrong code returns ok:false rather than raising, so the page can say "no
-- class has that code" instead of showing a database error to a student.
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

-- The site has no sign-in at all, so this is the one function in the whole
-- schema that answers an unauthenticated caller. It can do that safely
-- because it answers nothing without a code, and what it returns is what the
-- class already shares among itself.
revoke all on function public.class_board(text, int) from public;
grant execute on function public.class_board(text, int) to anon, authenticated;

revoke all on function public.new_view_code() from public;
revoke all on function public.without_transcript(text) from public;

commit;

-- What every class's view code is now. Give this to the class with the site
-- link; it is not the join code and does not let anybody into the class.
select name, join_code as "join code (app)", view_code as "view code (site)"
from public.classes order by created_at;
