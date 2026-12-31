-- HolagramX one-to-one voice/video calling.
-- Run this migration in Supabase before deploying the call-control function.

create table if not exists public.calls (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  caller_id uuid not null references auth.users(id) on delete cascade,
  callee_id uuid not null references auth.users(id) on delete cascade,
  call_type text not null check (call_type in ('audio', 'video')),
  status text not null default 'ringing'
    check (status in ('ringing', 'accepted', 'rejected', 'cancelled', 'missed', 'ended')),
  room_name text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '45 seconds'),
  accepted_at timestamptz,
  ended_at timestamptz,
  constraint calls_different_participants check (caller_id <> callee_id)
);

create index if not exists idx_calls_callee_status_created
  on public.calls (callee_id, status, created_at desc);
create index if not exists idx_calls_caller_status_created
  on public.calls (caller_id, status, created_at desc);
create index if not exists idx_calls_conversation_created
  on public.calls (conversation_id, created_at desc);

alter table public.calls enable row level security;

drop policy if exists calls_select_participants on public.calls;
create policy calls_select_participants
on public.calls for select to authenticated
using (auth.uid() = caller_id or auth.uid() = callee_id);

revoke all on public.calls from anon, authenticated;
grant select on public.calls to authenticated;

-- A stable advisory-lock order serializes call creation for both participants.
-- A user can only participate in one active call at a time.
create or replace function public.create_direct_call(
  p_conversation_id uuid,
  p_call_type text
)
returns public.calls
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_callee uuid;
  v_user1 uuid;
  v_user2 uuid;
  v_call_id uuid := gen_random_uuid();
  v_call public.calls;
  v_room_name text;
begin
  if v_caller is null then
    raise exception 'Not signed in';
  end if;

  if p_call_type not in ('audio', 'video') then
    raise exception 'Invalid call type';
  end if;

  select c.user1_id, c.user2_id
    into v_user1, v_user2
  from public.conversations c
  where c.id = p_conversation_id;

  if not found then
    raise exception 'Conversation not found';
  end if;

  if v_caller = v_user1 then
    v_callee := v_user2;
  elsif v_caller = v_user2 then
    v_callee := v_user1;
  else
    raise exception 'Not a participant in this conversation';
  end if;

  if v_callee is null or v_callee = v_caller then
    raise exception 'Invalid call recipient';
  end if;

  if v_caller::text < v_callee::text then
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_caller::text, 0));
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_callee::text, 0));
  else
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_callee::text, 0));
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_caller::text, 0));
  end if;

  update public.calls
  set status = 'missed', ended_at = now()
  where status = 'ringing'
    and expires_at <= now()
    and (caller_id in (v_caller, v_callee) or callee_id in (v_caller, v_callee));

  update public.calls
  set status = 'ended', ended_at = now()
  where status = 'accepted'
    and created_at < now() - interval '6 hours'
    and (caller_id in (v_caller, v_callee) or callee_id in (v_caller, v_callee));

  if exists (
    select 1
    from public.calls active_call
    where active_call.status in ('ringing', 'accepted')
      and (active_call.caller_id in (v_caller, v_callee)
        or active_call.callee_id in (v_caller, v_callee))
  ) then
    raise exception 'One of the participants is already in a call';
  end if;

  v_room_name := 'holagramx_' || replace(v_call_id::text, '-', '');

  insert into public.calls (
    id, conversation_id, caller_id, callee_id, call_type, status,
    room_name, expires_at
  ) values (
    v_call_id, p_conversation_id, v_caller, v_callee, p_call_type, 'ringing',
    v_room_name, now() + interval '45 seconds'
  ) returning * into v_call;

  return v_call;
end;
$$;

revoke all on function public.create_direct_call(uuid, text) from public, anon;
grant execute on function public.create_direct_call(uuid, text) to authenticated;

-- Realtime is used only for ringing and state changes while the app is open.
do $$
begin
  if not exists (
    select 1
    from pg_catalog.pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'calls'
  ) then
    alter publication supabase_realtime add table public.calls;
  end if;
end;
$$;
