-- Keeping the one table that grows without a ceiling from filling the tier.
--
-- Run after schema.sql. Safe to run twice.
--
-- Measured on a full term of fifty students -- 320 lectures, 160
-- announcements, 22,400 events -- the whole database came to 19 MB against a
-- 500 MB allowance. Of that, `events` was 10 MB, and more than half of the
-- 10 MB was one index nothing has ever used.
--
-- Everything else here is bounded by the size of a class. `events` is the
-- only table bounded by time, so it is the only one worth thinking about.

begin;

-- ---------------------------------------------------------------------------
-- The index that was never read
-- ---------------------------------------------------------------------------
--
-- A GIN index over the whole props blob, for querying inside it. Nothing in
-- the app, the portal or the study site ever has: the questions actually
-- asked are "how many events of this name, in this window", which
-- idx_events_name_ts answers, and that one is 176 kB rather than 5.4 MB.
--
-- At 22,400 rows it costs 5 MB. At a million it would cost a quarter of a
-- gigabyte, which is half the free tier spent on a question nobody asks.
--
-- If you ever do want to search inside props from the SQL editor, a plain
-- scan of a few hundred thousand rows takes well under a second, and the
-- index can come back in one line.
drop index if exists public.idx_events_props;

-- ---------------------------------------------------------------------------
-- Forgetting
-- ---------------------------------------------------------------------------
--
-- Telemetry is for noticing that something broke this week, not for keeping a
-- record of a student's term. Ninety days covers a semester's worth of "has
-- this got worse since the update" and nothing beyond it is ever looked at.
--
-- This matters more than the index. An event row is about 170 bytes of data
-- and 300 bytes of index; without a limit the table grows for as long as the
-- app is installed anywhere, and it is the only thing here that does.
create or replace function public.forget_old_events(p_days int default 90)
returns jsonb language plpgsql security definer
set search_path = public as $fn$
declare
  days int := greatest(coalesce(p_days, 90), 30);
  gone bigint;
begin
  if not public.is_admin() then
    raise exception 'not an admin';
  end if;

  delete from public.events where ts < now() - (days || ' days')::interval;
  get diagnostics gone = row_count;

  -- An install nobody has opened in a year is a phone that was wiped or a
  -- person who stopped. Keeping the row makes "installs" a number that only
  -- ever goes up, which is the least useful shape a number can have.
  delete from public.installs where last_seen < now() - interval '365 days';

  return jsonb_build_object('ok', true, 'events_deleted', gone, 'kept_days', days);
end;
$fn$;

revoke all on function public.forget_old_events(int) from public;
grant execute on function public.forget_old_events(int) to authenticated;

commit;

-- Run this now to clear anything already older than ninety days, and again
-- whenever you think of it. There is no scheduler on the free tier, and for
-- one class a table that is tidied once a term is tidy enough.
--
--   select public.forget_old_events();

-- What the two tables cost today.
select pg_size_pretty(pg_total_relation_size('public.events'))   as events,
       pg_size_pretty(pg_total_relation_size('public.installs')) as installs,
       (select count(*) from public.events)                      as event_rows,
       pg_size_pretty(pg_database_size(current_database()))      as whole_database;
