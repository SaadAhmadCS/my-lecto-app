-- December 2026 fixes. Run once in the Supabase SQL editor, after every
-- file in README.md. Safe to run again. Changes no row by itself: the clean-up
-- of transcripts already on the server is a separate file you run on purpose
-- (fix_2026_12_clean_transcripts.sql).
--
-- 1. The word-for-word transcript is cut out of shared lecture notes on the
--    server, whatever app version shares them. Versions before 1.3.3 sent it.
--    The study site's filter also catches "## Full transcript" now; it used
--    to match only a heading that was exactly "Transcript".
-- 2. The study site keeps an announcement that is still to come, however long
--    ago it was made. A quiz set in week one for week nine used to vanish.
-- 3. admin_export(): the whole class as one file, lecture notes included, for
--    the admin page's "Download a copy".
-- 4. delete_my_class_account(): Settings → Privacy & data → Delete my class
--    account, which Google Play requires. Removes the name, enrolments, CR
--    rights and the sign-in; shared lectures stay, as "A former classmate".
-- 5. The class feed sends a corrected lecture again, and tells phones what was
--    taken back or deleted, so they take it off too. Only to phones from
--    1.3.3; older ones are sent exactly what they were before. An
--    announcement's edit time is now set by the server, not the CR's phone.
--    Adds lecture_posts.edited_at and a small table of deleted ids.
-- 6. A shared lecture's name, subject, day, thanks and time are set by the
--    server, not the phone: nobody can post as someone else, or backdate a
--    lecture so that it never reaches anyone.

begin;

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
               ) order by s.name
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

-- ---------------------------------------------------------------------------
-- A whole class as one file
-- ---------------------------------------------------------------------------
--
-- For the admin page's "Download a copy", before deleting a class or just to
-- keep one. Everything the class shares, including the lecture notes and the
-- announcements, so the class could be put back by hand. Names come from
-- profiles; no push tokens and nothing from anybody's phone.
create or replace function public.admin_export(p_class uuid)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  select jsonb_build_object(
    'class', to_jsonb(c),
    'crs', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', cc.user_id,
               'name',    coalesce(p.display_name, 'Someone')))
      from public.class_crs cc
      left join public.profiles p on p.user_id = cc.user_id
      where cc.class_id = c.id), '[]'::jsonb),
    'subjects', coalesce((
      select jsonb_agg(to_jsonb(s) order by s.name)
      from public.class_subjects s where s.class_id = c.id), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(to_jsonb(sl) order by sl.subject_id, sl.weekday, sl.start_minute)
      from public.subject_slots sl
      join public.class_subjects s on s.id = sl.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'enrollments', coalesce((
      select jsonb_agg(to_jsonb(e) || jsonb_build_object(
               'name', coalesce(p.display_name, 'Someone')))
      from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      left join public.profiles p on p.user_id = e.user_id
      where s.class_id = c.id), '[]'::jsonb),
    'lectures', coalesce((
      select jsonb_agg(to_jsonb(l) order by l.lecture_date, l.created_at)
      from public.lecture_posts l
      join public.class_subjects s on s.id = l.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'posts', coalesce((
      select jsonb_agg(to_jsonb(cp) order by cp.created_at)
      from public.class_posts cp
      join public.class_subjects s on s.id = cp.subject_id
      where s.class_id = c.id), '[]'::jsonb),
    'made_at', now()
  )
  into out
  from public.classes c
  where c.id = p_class;

  if out is null then
    raise exception 'That class no longer exists.';
  end if;
  return out;
end;
$fn$;

revoke all on function public.admin_export(uuid) from public;
grant execute on function public.admin_export(uuid) to authenticated;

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

-- ---------------------------------------------------------------------------
-- Corrections and removals
-- ---------------------------------------------------------------------------
--
-- The feed used to send a lecture once, when it was first shared. A recorder
-- fixing a bad paste, or taking a lecture back, never reached a phone that
-- already had it; nor did a CR deleting an announcement. Phones from 1.3.3
-- ask for both (p_version 2). Older phones are sent exactly what they always
-- were: they replace a lecture's notes wholesale when it arrives again, and a
-- correction would wipe the ticks and notes a student had added.

-- When a lecture's title or notes last changed. Set here, never by a phone.
alter table public.lecture_posts
  add column if not exists edited_at timestamptz;

create index if not exists idx_lecture_posts_edited
  on public.lecture_posts (edited_at) where edited_at is not null;

create or replace function public.lecture_posts_touched()
returns trigger language plpgsql as $fn$
begin
  -- Runs after lecture_posts_no_transcript (triggers go in name order), so a
  -- transcript being cut off counts as a change and a re-save that changes
  -- nothing does not.
  if new.notes_markdown is distinct from old.notes_markdown
     or new.title is distinct from old.title then
    new.edited_at := now();
  else
    new.edited_at := old.edited_at;
  end if;
  return new;
end;
$fn$;

drop trigger if exists lecture_posts_touched on public.lecture_posts;
create trigger lecture_posts_touched
  before update on public.lecture_posts
  for each row execute function public.lecture_posts_touched();

-- An announcement's edit time came from the CR's phone. A phone clock running
-- behind put the edit before everybody's mark, so it never arrived; one
-- running ahead sent it again on every sync. The server's clock decides.
create or replace function public.class_posts_touched()
returns trigger language plpgsql as $fn$
begin
  if (new.kind, new.title, new.body, new.due_at, new.urgent)
       is distinct from (old.kind, old.title, old.body, old.due_at, old.urgent)
     or new.edited_at is distinct from old.edited_at then
    new.edited_at := now();
  end if;
  return new;
end;
$fn$;

drop trigger if exists class_posts_touched on public.class_posts;
create trigger class_posts_touched
  before update on public.class_posts
  for each row execute function public.class_posts_touched();

-- What a phone does not get to decide about a shared lecture: whose it is,
-- whose name is on it, which subject and day it belongs to, how many thanks
-- it has, or when it was shared. A borrowed name would let anybody post as
-- the CR, and a lecture dated last month would land behind every phone's
-- mark and never arrive. The database's own writes (the thanks count,
-- deleting an account) and the SQL editor are not phones, and pass.
-- The name the caller goes by in their class. Only ever their own.
create or replace function public.my_class_name()
returns text language sql security definer stable
set search_path = public as $fn$
  select nullif(trim(display_name), '') from public.profiles
  where user_id = auth.uid();
$fn$;

revoke all on function public.my_class_name() from public, anon;
grant execute on function public.my_class_name() to authenticated;

create or replace function public.lecture_posts_guard()
returns trigger language plpgsql
set search_path = public as $fn$
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    -- author_id is the caller's own: the insert policy refuses anything else.
    new.author_name := coalesce(public.my_class_name(), new.author_name);
    new.thanks     := 0;
    new.created_at := now();
    new.edited_at  := null;
  else
    new.author_id    := old.author_id;
    new.author_name  := old.author_name;
    new.subject_id   := old.subject_id;
    new.lecture_date := old.lecture_date;
    new.sitting      := old.sitting;
    new.thanks       := old.thanks;
    new.created_at   := old.created_at;
  end if;
  return new;
end;
$fn$;

drop trigger if exists lecture_posts_guard on public.lecture_posts;
create trigger lecture_posts_guard
  before insert or update on public.lecture_posts
  for each row execute function public.lecture_posts_guard();

-- What was taken back or deleted, so phones can take it off too. Only ids:
-- nothing that was in it is kept.
create table if not exists public.feed_gone (
  id         uuid primary key,
  subject_id uuid not null,
  gone_at    timestamptz not null default now()
);

create index if not exists idx_feed_gone_at on public.feed_gone (gone_at);

-- Read only by my_feed, which runs as its owner. Nobody else sees it.
alter table public.feed_gone enable row level security;
revoke all on public.feed_gone from anon, authenticated;

create or replace function public.feed_note_gone()
returns trigger language plpgsql security definer
set search_path = public as $fn$
begin
  -- A whole subject or class being deleted takes its posts with it; phones
  -- see the subject itself go, so there is nothing to note.
  if exists (select 1 from public.class_subjects where id = old.subject_id) then
    insert into public.feed_gone (id, subject_id)
    values (old.id, old.subject_id)
    on conflict (id) do update set gone_at = excluded.gone_at;
  end if;
  -- A year is longer than any phone goes without opening Lecto in a term.
  delete from public.feed_gone where gone_at < now() - interval '1 year';
  return old;
end;
$fn$;

drop trigger if exists lecture_posts_gone on public.lecture_posts;
create trigger lecture_posts_gone
  after delete on public.lecture_posts
  for each row execute function public.feed_note_gone();

drop trigger if exists class_posts_gone on public.class_posts;
create trigger class_posts_gone
  after delete on public.class_posts
  for each row execute function public.feed_note_gone();

-- ---------------------------------------------------------------------------
-- The feed
-- ---------------------------------------------------------------------------
--
-- Returns a page at a time rather than everything.
--
-- A term is roughly a hundred and fifty lectures, and a lecture's notes are
-- fifteen kilobytes, so "everything since null" is a two-megabyte reply — to
-- a phone on one bar in a lecture theatre. It would time out, retry, and time
-- out again, and the student would see an app that never fills in.
--
-- So: oldest first, capped, and `through` says where the next page starts.
-- `more` tells the phone to come straight back for it.
--
-- Where `through` is put matters more than anything else here, because
-- whatever is before it is never sent again:
--   * a list that came back full stops it at its own last row, not at the
--     newest thing in any list — a recent announcement used to carry the
--     mark past forty lectures that had not been sent yet;
--   * one microsecond before that row, because things saved together share
--     a time, and the ones that did not fit would otherwise be stepped over;
--   * never later than ten seconds ago. A lecture is stamped when its save
--     starts and seen when it finishes; one still saving while the page was
--     read would otherwise land behind the mark and never arrive.
-- Phones from 1.3.3 take things sent twice in their stride. Older ones get
-- the mark they always got.
drop function if exists public.my_feed(timestamptz, int);

create or replace function public.my_feed(
  p_since   timestamptz default null,
  p_limit   int default 40,
  p_version int default 1
)
returns jsonb language plpgsql security definer stable
set search_path = public as $fn$
declare
  n     int := least(greatest(coalesce(p_limit, 40), 5), 100);
  fresh boolean := coalesce(p_version, 1) >= 2;
begin
  return (
    with mine as (
      select e.subject_id, s.name as subject_name, s.color
      from public.enrollments e
      join public.class_subjects s on s.id = e.subject_id
      where e.user_id = auth.uid() and e.status = 'approved'
    ),
    lectures as (
      select * from (
        select lp.*, m.subject_name, m.color,
               case when fresh
                    then greatest(lp.created_at, coalesce(lp.edited_at, lp.created_at))
                    else lp.created_at end as touched
        from public.lecture_posts lp
        join mine m on m.subject_id = lp.subject_id
      ) x
      where p_since is null or x.touched > p_since
      order by x.touched, x.id
      limit n
    ),
    posts as (
      select * from (
        select cp.*, m.subject_name,
               greatest(cp.created_at, coalesce(cp.edited_at, cp.created_at)) as touched
        from public.class_posts cp
        join mine m on m.subject_id = cp.subject_id
      ) x
      where p_since is null or x.touched > p_since
      order by x.touched, x.id
      limit n * 3
    ),
    gone as (
      select g.id, g.gone_at
      from public.feed_gone g
      join mine m on m.subject_id = g.subject_id
      where fresh and (p_since is null or g.gone_at > p_since)
      order by g.gone_at, g.id
      limit 500
    ),
    edge as (
      select
        (select count(*) from lectures) >= n     as l_full,
        (select max(touched) from lectures)      as l_last,
        (select count(*) from posts)    >= n * 3 as p_full,
        (select max(touched) from posts)         as p_last,
        (select count(*) from gone)     >= 500   as g_full,
        (select max(gone_at) from gone)          as g_last
    )
    select jsonb_build_object(
      'v', 2,

      'lectures', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',           l.id,
                   'subject_id',   l.subject_id,
                   'subject',      l.subject_name,
                   'color',        l.color,
                   'lecture_date', l.lecture_date,
                   'title',        l.title,
                   'author',       l.author_name,
                   'author_is_me', l.author_id = auth.uid(),
                   'notes',        l.notes_markdown,
                   'minutes',      l.minutes,
                   'thanks',       l.thanks,
                   'created_at',   l.created_at,
                   'edited_at',    l.edited_at
                 ) order by l.touched, l.id
               )
        from lectures l
      ), '[]'::jsonb),

      'posts', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id',         p.id,
                   'subject_id', p.subject_id,
                   'subject',    p.subject_name,
                   'kind',       p.kind,
                   'title',      p.title,
                   'body',       p.body,
                   'due_at',     p.due_at,
                   'author',     p.author_name,
                   'urgent',     p.urgent,
                   'created_at', p.created_at,
                   'edited_at',  p.edited_at
                 ) order by p.touched, p.id
               )
        from posts p
      ), '[]'::jsonb),

      'gone', coalesce((
        select jsonb_agg(jsonb_build_object('id', g.id) order by g.gone_at, g.id)
        from gone g
      ), '[]'::jsonb),

      'through', (
        select case
          when fresh then greatest(p_since, least(
            now() - interval '10 seconds',
            case when e.l_full then e.l_last - interval '1 microsecond' end,
            case when e.p_full then e.p_last - interval '1 microsecond' end,
            case when e.g_full then e.g_last - interval '1 microsecond' end))
          when e.l_full or e.p_full then least(
            case when e.l_full then e.l_last end,
            case when e.p_full then e.p_last end)
          else greatest(p_since, e.l_last, e.p_last)
        end
        from edge e
      ),
      'more', (select e.l_full or e.p_full or e.g_full from edge e),
      'now', now()
    )
  );
end;
$fn$;

revoke all on function public.my_feed(timestamptz, int, int) from public;
grant execute on function public.my_feed(timestamptz, int, int) to authenticated;

commit;
