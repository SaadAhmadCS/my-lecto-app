-- Run this once, after schema.sql.
--
-- Why a function instead of inserting straight into the table:
--
-- Events are sent from phones that are usually offline, so a batch gets
-- retried whenever a response goes missing — and a retry must not double
-- count. The obvious answer, PostgREST's `resolution=ignore-duplicates`, is
-- `ON CONFLICT DO NOTHING`, and that makes Postgres read the conflicting row
-- to decide. Reading needs a SELECT policy, `anon` deliberately has none, and
-- the insert fails with "new row violates row-level security policy".
--
-- Dropping the dedupe instead would leave a worse bug: the unique index
-- raises 409 on the retry, the batch is never marked sent, and that phone's
-- queue is stuck for good.
--
-- So ingest goes through one function that runs as its owner. `anon` may call
-- it and nothing else: it still cannot read a single row of anybody's data.

create or replace function public.ingest_events(payload jsonb)
returns integer
language plpgsql
security definer
-- Without this, a caller could point `public` at their own schema and have
-- this function write somewhere else entirely.
set search_path = public
as $$
declare
  inserted integer;
begin
  if jsonb_typeof(payload) <> 'array' then
    raise exception 'payload must be a JSON array';
  end if;

  -- The app sends at most 100. A cap stops one caller with the anon key
  -- turning a free database into somebody's landfill in a single request.
  if jsonb_array_length(payload) > 200 then
    raise exception 'at most 200 events per call';
  end if;

  with incoming as (
    select
      (e ->> 'install_id')::uuid           as install_id,
      left(e ->> 'name', 64)               as name,
      (e ->> 'ts')::timestamptz            as ts,
      coalesce(e -> 'props', '{}'::jsonb)  as props
    from jsonb_array_elements(payload) as e
    where jsonb_exists(e, 'install_id')
      and jsonb_exists(e, 'name')
      and jsonb_exists(e, 'ts')
  ),
  ins as (
    insert into public.events (install_id, name, ts, props)
    select install_id, name, ts, props from incoming
    on conflict do nothing
    returning 1
  )
  select count(*) into inserted from ins;

  return inserted;
end;
$$;

revoke all on function public.ingest_events(jsonb) from public;
grant execute on function public.ingest_events(jsonb) to anon;


-- ---------------------------------------------------------------------------
-- Deletion has to go through a function too, and for a worse reason.
--
-- A plain DELETE from the phone looks like it works: PostgREST answers 204.
-- It deletes nothing. PostgREST wraps the delete in a CTE with RETURNING, so
-- SELECT policies are enforced, `anon` can see no rows, and there is nothing
-- to delete — but the 204 is indistinguishable from success.
--
-- That is the worst possible failure for this particular button. The app
-- tells somebody their data is gone, and it is all still there. So the app
-- calls this instead, and gets back the number of rows actually removed.
-- ---------------------------------------------------------------------------

create or replace function public.forget_install(p_install_id uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  removed integer;
begin
  delete from public.events where install_id = p_install_id;
  get diagnostics removed = row_count;

  delete from public.installs where install_id = p_install_id;

  return removed;
end;
$$;

revoke all on function public.forget_install(uuid) from public;
grant execute on function public.forget_install(uuid) to anon;
