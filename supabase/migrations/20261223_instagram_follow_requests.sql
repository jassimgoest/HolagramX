-- Instagram-style follow requests for private HolagramX accounts.
-- Apply after 20261223_account_privacy_and_password_recovery.sql.

create table if not exists public.follow_requests (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references public.profiles(id) on delete cascade,
  target_user_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'rejected')),
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  constraint follow_requests_no_self check (requester_id <> target_user_id),
  constraint follow_requests_pair_unique unique (requester_id, target_user_id)
);

create index if not exists idx_follow_requests_inbox
  on public.follow_requests(target_user_id, created_at desc)
  where status = 'pending';
create index if not exists idx_follow_requests_sender
  on public.follow_requests(requester_id, target_user_id);

alter table public.follow_requests enable row level security;
revoke all on public.follow_requests from public, anon;
grant select, delete on public.follow_requests to authenticated;

drop policy if exists follow_requests_read_participant on public.follow_requests;
create policy follow_requests_read_participant
on public.follow_requests for select to authenticated
using (requester_id = auth.uid() or target_user_id = auth.uid());

drop policy if exists follow_requests_cancel_own_pending on public.follow_requests;
create policy follow_requests_cancel_own_pending
on public.follow_requests for delete to authenticated
using (requester_id = auth.uid() and status = 'pending');

-- Private-account content is available to the owner and accepted followers.
create or replace function public.can_view_profile_content(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select not coalesce(p.is_private, false)
      or p.id = auth.uid()
      or exists (
        select 1 from public.follows f
        where f.follower_id = auth.uid()
          and f.following_id = p.id
      )
    from public.profiles p
    where p.id = p_profile_id
  ), false);
$$;
revoke all on function public.can_view_profile_content(uuid) from public;
grant execute on function public.can_view_profile_content(uuid) to anon, authenticated;

-- Public accounts are followed immediately. Private accounts create a request.
create or replace function public.request_follow(p_target_user_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_private boolean;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if p_target_user_id is null or p_target_user_id = v_user then
    raise exception 'Invalid follow target';
  end if;

  select coalesce(is_private, false) into v_private
  from public.profiles where id = p_target_user_id;
  if not found then raise exception 'Profile not found'; end if;

  if not v_private then
    insert into public.follows(follower_id, following_id)
    values (v_user, p_target_user_id)
    on conflict do nothing;
    delete from public.follow_requests
    where requester_id = v_user and target_user_id = p_target_user_id;
    return 'following';
  end if;

  if exists (
    select 1 from public.follows
    where follower_id = v_user and following_id = p_target_user_id
  ) then return 'following'; end if;

  insert into public.follow_requests(requester_id, target_user_id, status, created_at, responded_at)
  values (v_user, p_target_user_id, 'pending', now(), null)
  on conflict (requester_id, target_user_id)
  do update set status = 'pending', created_at = now(), responded_at = null;

  return 'requested';
end;
$$;

create or replace function public.respond_follow_request(
  p_request_id uuid,
  p_accept boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_request public.follow_requests%rowtype;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;

  select * into v_request
  from public.follow_requests
  where id = p_request_id and target_user_id = auth.uid()
  for update;

  if not found then raise exception 'Follow request not found'; end if;
  if v_request.status <> 'pending' then raise exception 'Request is no longer pending'; end if;

  if p_accept then
    insert into public.follows(follower_id, following_id)
    values (v_request.requester_id, v_request.target_user_id)
    on conflict do nothing;
    update public.follow_requests
      set status = 'accepted', responded_at = now()
      where id = p_request_id;
  else
    update public.follow_requests
      set status = 'rejected', responded_at = now()
      where id = p_request_id;
  end if;
end;
$$;

create or replace function public.unfollow_user(p_target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  delete from public.follows
  where follower_id = auth.uid() and following_id = p_target_user_id;
  delete from public.follow_requests
  where requester_id = auth.uid() and target_user_id = p_target_user_id
    and status = 'pending';
end;
$$;

revoke all on function public.request_follow(uuid) from public, anon;
revoke all on function public.respond_follow_request(uuid, boolean) from public, anon;
revoke all on function public.unfollow_user(uuid) from public, anon;
grant execute on function public.request_follow(uuid) to authenticated;
grant execute on function public.respond_follow_request(uuid, boolean) to authenticated;
grant execute on function public.unfollow_user(uuid) to authenticated;
