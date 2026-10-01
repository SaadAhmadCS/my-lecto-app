-- Point the push trigger at the Edge Function.
--
-- Separate from everything else because it is the one script that carries a
-- secret, and secrets do not belong in a repository. Fill in the two values
-- and run it in the SQL editor; never commit it with real values in.
--
-- The secret must match LECTO_PUSH_SECRET in the function's own environment:
--
--   supabase secrets set LECTO_PUSH_SECRET='<a long random string>'
--   supabase functions deploy notify-class --no-verify-jwt
--
-- Nothing in the database can read this table: RLS is on and it has no
-- policies at all, so only a SECURITY DEFINER function ever sees it.

create extension if not exists pg_net with schema extensions;

create table if not exists public.push_config (
  key   text primary key,
  value text not null
);
alter table public.push_config enable row level security;
revoke all on public.push_config from anon, authenticated;

insert into public.push_config (key, value) values
  ('function_url',
   'https://YOUR-PROJECT.supabase.co/functions/v1/notify-class'),
  ('secret', 'PASTE-THE-SAME-STRING-AS-LECTO_PUSH_SECRET')
on conflict (key) do update set value = excluded.value;

-- Should print two rows, each truncated.
select key, left(value, 18) || '…' as value from public.push_config;
