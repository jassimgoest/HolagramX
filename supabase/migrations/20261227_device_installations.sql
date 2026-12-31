-- Devices that receive push notifications (one row per app installation).
--
-- Why this migration exists:
--   * the table is now created / repaired by a migration (it may already exist
--     because it was made by hand in the dashboard);
--   * a phone that is used by two accounts must be able to move from one account
--     to the other. A plain upsert cannot do that under row level security (the
--     row still belongs to the first account), so the app registers a device
--     through register_device(), which re-assigns it to the caller;
--   * logging out removes the device, so a signed-out phone stops receiving the
--     previous account's notifications.
-- Run once in the Supabase SQL Editor (paste the SQL, not the file name).

create table if not exists public.device_installations (
  installation_id text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  platform text,
  updated_at timestamptz not null default now()
);

-- If the table was created by hand, make sure the columns exist.
alter table public.device_installations
  add column if not exists platform text;

alter table public.device_installations
  add column if not exists updated_at timestamptz not null default now();

create unique index if not exists device_installations_installation_id_key
  on public.device_installations (installation_id);

create index if not exists idx_device_installations_user
  on public.device_installations (user_id);

alter table public.device_installations enable row level security;

-- Remove any policies left by an earlier manual table setup. PostgreSQL
-- combines permissive policies with OR, so leaving an old broad policy could
-- accidentally keep direct writes or expose other users' device IDs.
do $$
declare
  existing_policy record;
begin
  for existing_policy in
    select policyname
    from pg_policies
    where schemaname = 'public'
      and tablename = 'device_installations'
  loop
    execute format(
      'drop policy if exists %I on public.device_installations',
      existing_policy.policyname
    );
  end loop;
end;
$$;

-- People may only see / remove their own devices. Writing goes through
-- register_device() so ownership can change when someone else logs in.
create policy device_installations_select_own
on public.device_installations for select to authenticated
using (user_id = auth.uid());

create policy device_installations_delete_own
on public.device_installations for delete to authenticated
using (user_id = auth.uid());

-- Explicitly remove any older table-level write grants. Registration must
-- happen only through the SECURITY DEFINER RPCs below.
revoke all on table public.device_installations from public, anon, authenticated;
grant select, delete on public.device_installations to authenticated;

-- Links this device to the signed-in user (moves it from a previous account).
create or replace function public.register_device(
  p_installation_id text,
  p_platform text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;

  if p_installation_id is null or length(btrim(p_installation_id)) < 8 then
    raise exception 'Invalid installation id';
  end if;

  insert into public.device_installations (installation_id, user_id, platform, updated_at)
  values (btrim(p_installation_id), auth.uid(), p_platform, now())
  on conflict (installation_id) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        updated_at = now();
end;
$$;

-- Called just before logging out.
create or replace function public.unregister_device(p_installation_id text)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.device_installations
  where installation_id = btrim(p_installation_id)
    and user_id = auth.uid();
$$;

revoke all on function public.register_device(text, text) from public, anon;
revoke all on function public.unregister_device(text) from public, anon;
grant execute on function public.register_device(text, text) to authenticated;
grant execute on function public.unregister_device(text) to authenticated;
