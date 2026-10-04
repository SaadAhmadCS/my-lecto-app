-- A subject can be taught twice in one day, and the database refused to
-- believe it.
--
-- Run after class_system.sql. Safe to run twice.
--
-- BCS-6A has Linear Algebra at 08:30 in G-09 and again at 13:30 in G-11, on
-- the same Monday. Two lectures, two rooms, different material. lecture_posts
-- was unique on (subject_id, lecture_date), so the second one could not be
-- published at all: whoever recorded the afternoon class was told "somebody
-- has already posted this lecture", every Monday, for the whole term.
--
-- The constraint was not pointless. It does two real jobs:
--
--   * it stops two people spending an evening on the same lecture, by telling
--     the second one it is already done; and
--   * it lets the person who published it replace their own notes when the
--     paste came out wrong, because the upsert finds the row again.
--
-- So it is not dropped, it is corrected. A `sitting` says which of the day's
-- classes this was, and the key becomes (subject, date, sitting). Both jobs
-- still work -- within a sitting -- and a subject that meets twice can have
-- two lectures.

begin;

alter table public.lecture_posts
  add column if not exists sitting int not null default 1;

-- The old key has to go before the new one can mean anything. It was created
-- unnamed by `unique (subject_id, lecture_date)`, so it is found by shape
-- rather than by a name anybody chose.
do $$
declare
  old_name text;
begin
  select c.conname into old_name
  from pg_constraint c
  join pg_class t on t.oid = c.conrelid
  where t.relname = 'lecture_posts'
    and c.contype = 'u'
    and (
      select array_agg(a.attname order by a.attname)
      from unnest(c.conkey) k
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k
    ) = array['lecture_date', 'subject_id']::name[];

  if old_name is not null then
    execute format('alter table public.lecture_posts drop constraint %I', old_name);
    raise notice 'dropped the old one-per-day constraint (%)', old_name;
  end if;
end $$;

alter table public.lecture_posts
  drop constraint if exists lecture_posts_subject_date_sitting_key;
alter table public.lecture_posts
  add constraint lecture_posts_subject_date_sitting_key
  unique (subject_id, lecture_date, sitting);

-- ---------------------------------------------------------------------------
-- Which sitting is this?
-- ---------------------------------------------------------------------------
--
-- The app does not ask anybody to choose. It asks the database, which knows
-- how many times the subject meets that weekday and what has been published
-- already, and gets back the first free one.
--
-- Returning 1 when everything is taken is deliberate: the publish then hits
-- the key, the upsert finds the caller's own row, and replacing your own bad
-- paste still works exactly as it did.
create or replace function public.next_sitting(
  p_subject uuid,
  p_date    date
)
returns int language plpgsql stable
set search_path = public as $fn$
declare
  meets int;
  taken int[];
  n     int;
begin
  select count(*) into meets
  from public.subject_slots
  where subject_id = p_subject
    and weekday = 1 + ((extract(isodow from p_date)::int - 1) % 7);

  meets := greatest(coalesce(meets, 1), 1);

  select coalesce(array_agg(sitting), '{}') into taken
  from public.lecture_posts
  where subject_id = p_subject and lecture_date = p_date;

  for n in 1..meets loop
    if not (n = any(taken)) then
      return n;
    end if;
  end loop;

  return 1;
end;
$fn$;

revoke all on function public.next_sitting(uuid, date) from public;
grant execute on function public.next_sitting(uuid, date) to anon, authenticated;

commit;

-- What the class has now, and how many of them share a day.
select s.name,
       l.lecture_date,
       count(*) as lectures_that_day
from public.lecture_posts l
join public.class_subjects s on s.id = l.subject_id
group by s.name, l.lecture_date
having count(*) > 1
order by l.lecture_date desc;
