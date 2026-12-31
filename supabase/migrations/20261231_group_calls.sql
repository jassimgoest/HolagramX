-- HolagramX multi-participant voice/video calls over the existing LiveKit setup.
-- Apply after the group-chat migration 20261223_group_chat_and_security.sql.

create table if not exists public.group_calls (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.chat_groups(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  call_type text not null check (call_type in ('audio', 'video')),
  status text not null default 'active' check (status in ('active', 'ended')),
  room_name text not null unique,
  created_at timestamptz not null default now(),
  ended_at timestamptz
);

create table if not exists public.group_call_participants (
  call_id uuid not null references public.group_calls(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'invited'
    check (status in ('invited', 'joined', 'declined', 'left')),
  invited_at timestamptz not null default now(),
  joined_at timestamptz,
  left_at timestamptz,
  primary key (call_id, user_id)
);

create index if not exists idx_group_calls_group_created
  on public.group_calls (group_id, created_at desc);
create index if not exists idx_group_call_participants_user_status
  on public.group_call_participants (user_id, status, invited_at desc);

alter table public.group_calls enable row level security;
alter table public.group_call_participants enable row level security;

-- Members can read calls and participant states belonging to their group.
drop policy if exists group_calls_select_members on public.group_calls;
create policy group_calls_select_members
on public.group_calls for select to authenticated
using (
  exists (
    select 1 from public.chat_group_members gm
    where gm.group_id = group_calls.group_id
      and gm.user_id = auth.uid()
  )
);

drop policy if exists group_call_participants_select_members on public.group_call_participants;
create policy group_call_participants_select_members
on public.group_call_participants for select to authenticated
using (
  exists (
    select 1
    from public.group_calls gc
    join public.chat_group_members gm on gm.group_id = gc.group_id
    where gc.id = group_call_participants.call_id
      and gm.user_id = auth.uid()
  )
);

revoke all on public.group_calls, public.group_call_participants from anon, authenticated;
grant select on public.group_calls, public.group_call_participants to authenticated;

-- Call updates are broadcast so all participants leave together when the owner ends it.
do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'group_calls'
  ) then
    alter publication supabase_realtime add table public.group_calls;
  end if;
  if not exists (
    select 1 from pg_catalog.pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'group_call_participants'
  ) then
    alter publication supabase_realtime add table public.group_call_participants;
  end if;
end;
$$;
