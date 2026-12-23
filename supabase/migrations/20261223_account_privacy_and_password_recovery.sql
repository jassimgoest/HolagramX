-- HolagramX account privacy and password recovery protections.
-- Apply after the existing profiles, follows, posts and post-media setup.

alter table public.profiles
  add column if not exists is_private boolean not null default false;

-- A private account's posts are visible only to the owner or to users who
-- follow each other in both directions. Public accounts remain publicly viewable.
create or replace function public.can_view_profile_content(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select
      not coalesce(profile.is_private, false)
      or profile.id = auth.uid()
      or exists (
        select 1
        from public.follows viewer_follows
        join public.follows owner_follows
          on owner_follows.follower_id = profile.id
         and owner_follows.following_id = auth.uid()
        where viewer_follows.follower_id = auth.uid()
          and viewer_follows.following_id = profile.id
      )
    from public.profiles profile
    where profile.id = p_profile_id
  ), false);
$$;

revoke all on function public.can_view_profile_content(uuid) from public;
grant execute on function public.can_view_profile_content(uuid)
  to anon, authenticated;

-- A RESTRICTIVE policy is intentional: it is AND-ed with existing SELECT
-- policies, so an older broad posts policy cannot bypass private-account rules.
alter table public.posts enable row level security;

drop policy if exists posts_private_account_visibility_guard on public.posts;
create policy posts_private_account_visibility_guard
on public.posts
as restrictive
for select
to public
using (public.can_view_profile_content(user_id));

-- Post media must not remain in a public bucket, otherwise a copied media URL
-- could bypass the posts table's RLS policy.
insert into storage.buckets (id, name, public)
values ('post-media', 'post-media', false)
on conflict (id) do update
set public = false;

drop policy if exists post_media_select_visible on storage.objects;
create policy post_media_select_visible
on storage.objects
for select
to authenticated
using (
  bucket_id = 'post-media'
  and public.can_view_profile_content(((storage.foldername(name))[1])::uuid)
);

drop policy if exists post_media_select_visibility_guard on storage.objects;
create policy post_media_select_visibility_guard
on storage.objects
as restrictive
for select
to public
using (
  bucket_id <> 'post-media'
  or (
    (storage.foldername(name))[1] is not null
    and public.can_view_profile_content(((storage.foldername(name))[1])::uuid)
  )
);

drop policy if exists post_media_insert_own on storage.objects;
create policy post_media_insert_own
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'post-media'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists post_media_insert_owner_guard on storage.objects;
create policy post_media_insert_owner_guard
on storage.objects
as restrictive
for insert
to public
with check (
  bucket_id <> 'post-media'
  or (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists post_media_update_own on storage.objects;
create policy post_media_update_own
on storage.objects
for update
to authenticated
using (
  bucket_id = 'post-media'
  and (storage.foldername(name))[1] = auth.uid()::text
)
with check (
  bucket_id = 'post-media'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists post_media_update_owner_guard on storage.objects;
create policy post_media_update_owner_guard
on storage.objects
as restrictive
for update
to public
using (
  bucket_id <> 'post-media'
  or (storage.foldername(name))[1] = auth.uid()::text
)
with check (
  bucket_id <> 'post-media'
  or (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists post_media_delete_own on storage.objects;
create policy post_media_delete_own
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'post-media'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists post_media_delete_owner_guard on storage.objects;
create policy post_media_delete_owner_guard
on storage.objects
as restrictive
for delete
to public
using (
  bucket_id <> 'post-media'
  or (storage.foldername(name))[1] = auth.uid()::text
);

-- Password reset limiter. The table is inaccessible to client roles.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to service_role;

create table if not exists private.password_reset_rate_limits (
  email_hash text primary key check (email_hash ~ '^[0-9a-f]{64}$'),
  request_count integer not null default 0 check (request_count >= 0),
  blocked_until timestamptz,
  updated_at timestamptz not null default now()
);

alter table private.password_reset_rate_limits enable row level security;
revoke all on private.password_reset_rate_limits from public, anon, authenticated;
grant all on private.password_reset_rate_limits to service_role;

create or replace function public.consume_password_reset_attempt(p_email_hash text)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, private
as $$
declare
  v_count integer;
  v_blocked_until timestamptz;
begin
  if p_email_hash is null or p_email_hash !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  insert into private.password_reset_rate_limits (
    email_hash, request_count, blocked_until, updated_at
  )
  values (p_email_hash, 0, null, clock_timestamp())
  on conflict (email_hash) do nothing;

  select request_count, blocked_until
    into v_count, v_blocked_until
  from private.password_reset_rate_limits
  where email_hash = p_email_hash
  for update;

  if v_blocked_until is not null and v_blocked_until > clock_timestamp() then
    return false;
  end if;

  if v_blocked_until is not null then
    v_count := 0;
  end if;

  v_count := v_count + 1;

  update private.password_reset_rate_limits
  set request_count = v_count,
      blocked_until = case
        when v_count >= 4 then clock_timestamp() + interval '24 hours'
        else null
      end,
      updated_at = clock_timestamp()
  where email_hash = p_email_hash;

  -- The fourth request is accepted; subsequent requests are blocked for 24h.
  return true;
end;
$$;

create or replace function public.clear_password_reset_attempt(p_email_hash text)
returns void
language sql
security definer
set search_path = pg_catalog, private
as $$
  delete from private.password_reset_rate_limits
  where email_hash = p_email_hash;
$$;

revoke all on function public.consume_password_reset_attempt(text)
  from public, anon, authenticated;
revoke all on function public.clear_password_reset_attempt(text)
  from public, anon, authenticated;
grant execute on function public.consume_password_reset_attempt(text)
  to service_role;
grant execute on function public.clear_password_reset_attempt(text)
  to service_role;
