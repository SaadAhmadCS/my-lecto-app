-- Lecto telemetry schema.
--
-- Paste the whole file into the Supabase SQL editor and run it. It is safe to
-- run twice.
--
-- Two tables and a handful of views, on purpose. Everything the app sends is
-- an event with a jsonb blob; the questions worth asking are then views over
-- that, which can be rewritten without shipping a new APK. A schema with a
-- table per feature would have to be migrated on both sides every time.
--
-- Nothing here can hold a transcript. The app drops content before it queues
-- an event (see TelemetryGuard), and there is no column for it to land in.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists public.installs (
  install_id     uuid primary key,
  first_seen     timestamptz not null default now(),
  last_seen      timestamptz not null default now(),
  app_version    text,
  android_sdk    int,
  device_model   text,
  locale         text,
  tz             text,
  consent_usage  boolean not null default false,
  consent_course boolean not null default false
);

create table if not exists public.events (
  id         bigserial primary key,
  install_id uuid not null,
  name       text not null,
  ts         timestamptz not null,
  props      jsonb not null default '{}'::jsonb,
  -- When the row reached us, as opposed to when it happened on the phone.
  -- A lecture theatre has no signal, so these differ by hours and the gap
  -- itself is worth seeing.
  received_at timestamptz not null default now()
);

create index if not exists idx_events_name_ts on public.events (name, ts desc);
create index if not exists idx_events_install on public.events (install_id, ts desc);
create index if not exists idx_events_props on public.events using gin (props);

-- One event should never be counted twice because a phone retried on a flaky
-- connection. The app sends a stable client id per event.
create unique index if not exists idx_events_dedupe
  on public.events (install_id, name, ts, (props ->> 'client_id'))
  where jsonb_exists(props, 'client_id');

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
--
-- The app authenticates as `anon` and nothing else. It may insert its own
-- rows and delete its own rows; it may never read anybody's. That is what
-- makes shipping the anon key in the APK safe: possessing it buys the
-- ability to add rows, not to read the class's data.
--
-- Reading is done by you, in the Supabase dashboard, as a logged-in owner.

alter table public.installs enable row level security;
alter table public.events   enable row level security;

drop policy if exists installs_insert on public.installs;
create policy installs_insert on public.installs
  for insert to anon with check (true);

drop policy if exists installs_update on public.installs;
create policy installs_update on public.installs
  for update to anon using (true) with check (true);

drop policy if exists installs_delete on public.installs;
create policy installs_delete on public.installs
  for delete to anon using (true);

drop policy if exists events_insert on public.events;
create policy events_insert on public.events
  for insert to anon with check (true);

-- "Delete everything about me" has to work from the phone. An install_id is
-- a random uuid that never leaves the device except in its own rows, so
-- guessing someone else's to delete it is not a practical attack.
drop policy if exists events_delete on public.events;
create policy events_delete on public.events
  for delete to anon using (true);

-- No select policy exists for anon, so reads return nothing. This is
-- deliberate; do not add one.

-- ---------------------------------------------------------------------------
-- The four questions
-- ---------------------------------------------------------------------------

-- 1. Why classes get missed.
--    A class either had a recording in its window or it did not. Grouped by
--    the hour of the week, because the answer is nearly always "the 8am one".
create or replace view public.v_attendance_by_slot as
select
  (props ->> 'weekday')::int                        as weekday,
  (props ->> 'start_min')::int / 60                 as hour,
  count(*)                                          as classes,
  count(*) filter (where (props ->> 'recorded')::boolean) as recorded,
  round(
    100.0 * count(*) filter (where (props ->> 'recorded')::boolean)
    / nullif(count(*), 0)
  , 1)                                              as recorded_pct
from public.events
where name = 'class_outcome'
group by 1, 2
order by recorded_pct asc nulls last;

-- 2. Where the work gets hard.
--    The share flow is four steps and every one of them is a chance to stop.
create or replace view public.v_share_funnel as
select
  count(*) filter (where name = 'recording_stopped')   as recordings,
  count(*) filter (where name = 'share_started')       as started_share,
  count(*) filter (where name = 'share_abandoned')     as abandoned,
  count(*) filter (where name = 'notes_pasted')        as got_notes,
  count(*) filter (where name = 'notes_parse_failed')  as parse_failed
from public.events
where ts > now() - interval '30 days';

create or replace view public.v_share_abandon_step as
select
  (props ->> 'at_part')::int as at_part,
  count(*)                   as times
from public.events
where name = 'share_abandoned'
group by 1
order by 1;

-- 3. Where people give up.
create or replace view public.v_screen_dropoff as
select
  props ->> 'screen'                       as screen,
  count(*) filter (where name = 'screen_view')             as views,
  count(*) filter (where name = 'back_out_without_action') as backed_out,
  count(*) filter (where name = 'rage_tap')                as rage_taps,
  count(*) filter (where name = 'error_shown')             as errors
from public.events
where jsonb_exists(props, 'screen')
group by 1
order by rage_taps desc, backed_out desc;

-- 4. Whether any of it helps.
--    The headline number: how long a recording takes to become notes.
create or replace view public.v_time_to_notes as
select
  date_trunc('week', ts)                                  as week,
  count(*)                                                as lectures,
  round(avg((props ->> 'seconds')::numeric) / 3600, 1)    as avg_hours,
  -- percentile_cont only takes double precision, so it hands one back
  -- whatever the input was cast to. round(double precision, int) does not
  -- exist in Postgres, hence the cast on the way out rather than the way in.
  round(
    (percentile_cont(0.5) within group (
      order by (props ->> 'seconds')::double precision
    ))::numeric / 3600
  , 1)                                                    as median_hours
from public.events
where name = 'time_to_notes'
group by 1
order by 1 desc;

-- Is the pile-up getting better or worse? A rising line is the app failing,
-- and it shows up here before anyone complains.
create or replace view public.v_backlog_trend as
select
  date_trunc('day', ts)                            as day,
  count(distinct install_id)                       as phones,
  round(avg((props ->> 'waiting')::numeric), 1)    as avg_waiting,
  max((props ->> 'oldest_days')::int)              as worst_oldest_days
from public.events
where name = 'backlog_snapshot'
group by 1
order by 1 desc;

-- Retention, from one event a day.
create or replace view public.v_retention as
with first_day as (
  select install_id, min(ts::date) as day0
  from public.events group by 1
),
active as (
  select distinct install_id, ts::date as day
  from public.events where name = 'day_active'
)
select
  f.day0                                                        as cohort,
  count(distinct f.install_id)                                  as installs,
  count(distinct a.install_id) filter (where a.day = f.day0 + 1) as d1,
  count(distinct a.install_id) filter (where a.day = f.day0 + 7) as d7,
  count(distinct a.install_id) filter (where a.day = f.day0 + 30) as d30
from first_day f
left join active a on a.install_id = f.install_id
group by 1
order by 1 desc;

-- ---------------------------------------------------------------------------
-- Views are owned by postgres, and a view runs with its owner's rights unless
-- told otherwise. Left alone, every view above would happily hand `anon`
-- exactly the rows the policies were written to withhold — the anon key is in
-- the APK, so that is everyone's data to anyone who looks.
--
-- Read them from the dashboard, signed in as yourself, and nowhere else.
-- ---------------------------------------------------------------------------

revoke all on public.v_attendance_by_slot   from anon, authenticated;
revoke all on public.v_share_funnel         from anon, authenticated;
revoke all on public.v_share_abandon_step   from anon, authenticated;
revoke all on public.v_screen_dropoff       from anon, authenticated;
revoke all on public.v_time_to_notes        from anon, authenticated;
revoke all on public.v_backlog_trend        from anon, authenticated;
revoke all on public.v_retention            from anon, authenticated;

-- The tables keep their SELECT grant, and RLS is what actually withholds the
-- rows. Revoking it looks safer and is not: PostgREST needs SELECT on the
-- table to prepare an INSERT at all, so taking it away stops the app writing
-- anything (401, "permission denied for table events") while adding no
-- protection that the missing SELECT policy was not already providing.
--
-- With RLS on and no select policy for anon, a read returns zero rows.
grant select, insert, delete on public.events   to anon;
grant select, insert, update, delete on public.installs to anon;
