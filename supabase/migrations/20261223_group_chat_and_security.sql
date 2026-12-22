-- HolagramX group messaging foundation.
-- Apply after the existing profiles, follows, conversations and messages schema.

create table if not exists public.chat_groups (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 60),
  created_by uuid not null references auth.users(id) on delete cascade,
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.chat_group_members (
  group_id uuid not null references public.chat_groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'admin', 'member')),
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);

create table if not exists public.chat_group_messages (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null references public.chat_groups(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  content text not null default '',
  message_type text not null default 'text' check (message_type in ('text', 'image', 'video')),
  media_path text,
  created_at timestamptz not null default now(),
  constraint chat_group_message_content_check
    check (
      (message_type = 'text' and char_length(btrim(content)) > 0 and char_length(content) <= 10000 and media_path is null)
      or
      (message_type in ('image', 'video') and media_path is not null)
    )
);

create index if not exists idx_chat_group_members_user
  on public.chat_group_members(user_id, group_id);
create index if not exists idx_chat_group_messages_group_created
  on public.chat_group_messages(group_id, created_at desc, id desc);
create index if not exists idx_chat_groups_created_by
  on public.chat_groups(created_by, created_at desc);


-- Single indexed inbox query replaces per-conversation message/profile round trips.
create or replace function public.get_direct_chat_inbox()
returns table (
  conversation_id uuid,
  peer_id uuid,
  full_name text,
  username text,
  avatar_url text,
  last_message text,
  last_message_type text,
  last_message_at timestamptz
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    c.id,
    case when c.user1_id = auth.uid() then c.user2_id else c.user1_id end,
    p.full_name,
    p.username,
    p.avatar_url,
    coalesce(m.content, ''),
    coalesce(m.message_type, 'text'),
    coalesce(m.created_at, c.created_at)
  from public.conversations c
  join public.profiles p
    on p.id = case when c.user1_id = auth.uid() then c.user2_id else c.user1_id end
  left join lateral (
    select msg.content, msg.message_type, msg.created_at
    from public.messages msg
    where msg.conversation_id = c.id
    order by msg.created_at desc, msg.id desc
    limit 1
  ) m on true
  where c.user1_id = auth.uid() or c.user2_id = auth.uid()
  order by coalesce(m.created_at, c.created_at) desc, c.id desc;
$$;

revoke all on function public.get_direct_chat_inbox() from public, anon;
grant execute on function public.get_direct_chat_inbox() to authenticated;

create or replace function public.get_group_chat_inbox()
returns table (
  group_id uuid,
  name text,
  created_by uuid,
  member_count bigint,
  my_role text,
  last_message text,
  last_message_type text,
  last_message_at timestamptz
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    g.id,
    g.name,
    g.created_by,
    (select count(*) from public.chat_group_members members where members.group_id = g.id),
    mine.role,
    coalesce(m.content, ''),
    coalesce(m.message_type, 'text'),
    coalesce(m.created_at, g.created_at)
  from public.chat_groups g
  join public.chat_group_members mine
    on mine.group_id = g.id and mine.user_id = auth.uid()
  left join lateral (
    select msg.content, msg.message_type, msg.created_at
    from public.chat_group_messages msg
    where msg.group_id = g.id
    order by msg.created_at desc, msg.id desc
    limit 1
  ) m on true
  order by coalesce(m.created_at, g.created_at) desc, g.id desc;
$$;

revoke all on function public.get_group_chat_inbox() from public, anon;
grant execute on function public.get_group_chat_inbox() to authenticated;

alter table public.chat_groups enable row level security;
alter table public.chat_group_members enable row level security;
alter table public.chat_group_messages enable row level security;

create or replace function public.is_chat_group_member(
  p_group_id uuid,
  p_user_id uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.chat_group_members gm
    where gm.group_id = p_group_id and gm.user_id = p_user_id
  );
$$;

create or replace function public.is_chat_group_admin(
  p_group_id uuid,
  p_user_id uuid default auth.uid()
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.chat_group_members gm
    where gm.group_id = p_group_id
      and gm.user_id = p_user_id
      and gm.role in ('owner', 'admin')
  );
$$;

grant execute on function public.is_chat_group_member(uuid, uuid) to authenticated;
grant execute on function public.is_chat_group_admin(uuid, uuid) to authenticated;

drop policy if exists chat_groups_select_member on public.chat_groups;
create policy chat_groups_select_member
on public.chat_groups for select to authenticated
using (public.is_chat_group_member(chat_groups.id, auth.uid()));

drop policy if exists chat_group_members_select_member on public.chat_group_members;
create policy chat_group_members_select_member
on public.chat_group_members for select to authenticated
using (public.is_chat_group_member(chat_group_members.group_id, auth.uid()));

drop policy if exists chat_group_messages_select_member on public.chat_group_messages;
create policy chat_group_messages_select_member
on public.chat_group_messages for select to authenticated
using (public.is_chat_group_member(chat_group_messages.group_id, auth.uid()));

drop policy if exists chat_group_messages_insert_member on public.chat_group_messages;
create policy chat_group_messages_insert_member
on public.chat_group_messages for insert to authenticated
with check (
  sender_id = auth.uid()
  and public.is_chat_group_member(chat_group_messages.group_id, auth.uid())
);

revoke all on public.chat_groups, public.chat_group_members, public.chat_group_messages
from anon, authenticated;
grant select on public.chat_groups, public.chat_group_members, public.chat_group_messages
to authenticated;
grant insert on public.chat_group_messages to authenticated;

-- Only the authenticated caller can create a group. Every initial member must
-- follow the creator AND be followed by the creator.
create or replace function public.create_chat_group(
  p_name text,
  p_member_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_group_id uuid;
  v_member_count integer;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  if p_name is null or char_length(btrim(p_name)) < 2 or char_length(btrim(p_name)) > 60 then
    raise exception 'Group name must be between 2 and 60 characters';
  end if;

  select count(distinct member_id)
    into v_member_count
  from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
  where member_id is not null and member_id <> v_user;

  if v_member_count < 1 then
    raise exception 'Select at least one other member';
  end if;

  if v_member_count > 100 then
    raise exception 'A group can have at most 100 additional members';
  end if;

  if exists (
    select 1
    from (
      select distinct member_id
      from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
      where member_id is not null and member_id <> v_user
    ) selected
    where not exists (
      select 1 from public.follows f
      where f.follower_id = v_user and f.following_id = selected.member_id
    )
    or not exists (
      select 1 from public.follows f
      where f.follower_id = selected.member_id and f.following_id = v_user
    )
  ) then
    raise exception 'You can only add users who follow you and whom you follow';
  end if;

  insert into public.chat_groups(name, created_by)
  values (btrim(p_name), v_user)
  returning id into v_group_id;

  insert into public.chat_group_members(group_id, user_id, role)
  values (v_group_id, v_user, 'owner');

  insert into public.chat_group_members(group_id, user_id, role)
  select v_group_id, selected.member_id, 'member'
  from (
    select distinct member_id
    from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
    where member_id is not null and member_id <> v_user
  ) selected;

  return v_group_id;
end;
$$;

-- Candidate list is derived server-side; clients cannot widen it by changing filters.
create or replace function public.get_mutual_follow_group_candidates()
returns table (
  id uuid,
  full_name text,
  username text,
  avatar_url text
)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, p.username, p.avatar_url
  from public.profiles p
  where p.id <> auth.uid()
    and exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid() and f.following_id = p.id
    )
    and exists (
      select 1 from public.follows f
      where f.follower_id = p.id and f.following_id = auth.uid()
    )
  order by coalesce(nullif(p.full_name, ''), p.username)
  limit 500;
$$;

create or replace function public.add_chat_group_members(
  p_group_id uuid,
  p_member_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_added integer := 0;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  if not exists (
    select 1 from public.chat_groups g
    join public.chat_group_members gm
      on gm.group_id = g.id
    where g.id = p_group_id
      and g.created_by = v_user
      and gm.user_id = v_user
      and gm.role = 'owner'
  ) then
    raise exception 'Only the group creator can add members';
  end if;

  if exists (
    select 1
    from (
      select distinct member_id
      from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
      where member_id is not null
    ) selected
    where not exists (
      select 1 from public.follows f
      where f.follower_id = v_user and f.following_id = selected.member_id
    )
    or not exists (
      select 1 from public.follows f
      where f.follower_id = selected.member_id and f.following_id = v_user
    )
  ) then
    raise exception 'You can only add mutual followers';
  end if;

  if (
    select count(*) from public.chat_group_members gm
    where gm.group_id = p_group_id
  ) + (
    select count(*)
    from (
      select distinct member_id
      from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
      where member_id is not null
        and member_id <> v_user
        and not exists (
          select 1 from public.chat_group_members existing
          where existing.group_id = p_group_id
            and existing.user_id = u.member_id
        )
    ) selected
  ) > 101 then
    raise exception 'A group can have at most 100 additional members';
  end if;

  insert into public.chat_group_members(group_id, user_id, role)
  select p_group_id, selected.member_id, 'member'
  from (
    select distinct member_id
    from unnest(coalesce(p_member_ids, '{}'::uuid[])) as u(member_id)
    where member_id is not null and member_id <> v_user
  ) selected
  on conflict (group_id, user_id) do nothing;

  get diagnostics v_added = row_count;
  return v_added;
end;
$$;

create or replace function public.leave_chat_group(p_group_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user uuid := auth.uid();
  v_owner uuid;
  v_new_owner uuid;
begin
  if v_user is null then raise exception 'Authentication required'; end if;

  select created_by into v_owner
  from public.chat_groups where id = p_group_id for update;

  if v_owner is null then raise exception 'Group not found'; end if;

  if v_owner = v_user then
    select user_id into v_new_owner
    from public.chat_group_members
    where group_id = p_group_id and user_id <> v_user
    order by case role when 'admin' then 0 else 1 end, joined_at
    limit 1;

    if v_new_owner is null then
      delete from public.chat_groups where id = p_group_id;
      return;
    end if;

    update public.chat_groups set created_by = v_new_owner where id = p_group_id;
    update public.chat_group_members set role = 'owner'
    where group_id = p_group_id and user_id = v_new_owner;
  end if;

  delete from public.chat_group_members
  where group_id = p_group_id and user_id = v_user;
end;
$$;

grant execute on function public.create_chat_group(text, uuid[]) to authenticated;
grant execute on function public.get_mutual_follow_group_candidates() to authenticated;
grant execute on function public.add_chat_group_members(uuid, uuid[]) to authenticated;
grant execute on function public.leave_chat_group(uuid) to authenticated;

create or replace function public.get_posts_page(
  p_user_id uuid default null,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  user_id uuid,
  caption text,
  media_path text,
  media_type text,
  created_at timestamptz,
  likes_count bigint,
  is_liked boolean,
  followers_count bigint,
  is_following boolean,
  full_name text,
  username text,
  avatar_url text
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    post.id,
    post.user_id,
    post.caption,
    post.media_path,
    post.media_type,
    post.created_at,
    (select count(*) from public.post_likes likes where likes.post_id = post.id),
    exists (
      select 1 from public.post_likes own_like
      where own_like.post_id = post.id and own_like.user_id = auth.uid()
    ),
    (select count(*) from public.follows followers where followers.following_id = post.user_id),
    exists (
      select 1 from public.follows following
      where following.follower_id = auth.uid()
        and following.following_id = post.user_id
    ),
    profile.full_name,
    profile.username,
    profile.avatar_url
  from public.posts post
  join public.profiles profile on profile.id = post.user_id
  where (p_user_id is null or post.user_id = p_user_id)
    and (
      p_before_created_at is null
      or post.created_at < p_before_created_at
      or (post.created_at = p_before_created_at and post.id < p_before_id)
    )
  order by post.created_at desc, post.id desc
  limit greatest(1, least(coalesce(p_limit, 20), 1000));
$$;


create or replace function public.get_profile_stats(p_profile_id uuid)
returns table (
  followers_count bigint,
  following_count bigint,
  is_following boolean
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    (select count(*) from public.follows f where f.following_id = p_profile_id),
    (select count(*) from public.follows f where f.follower_id = p_profile_id),
    exists (
      select 1 from public.follows f
      where f.follower_id = auth.uid()
        and f.following_id = p_profile_id
    );
$$;

revoke all on function public.get_profile_stats(uuid) from public, anon;
grant execute on function public.get_profile_stats(uuid) to authenticated;

revoke all on function public.get_posts_page(uuid, timestamptz, uuid, integer) from public, anon;
grant execute on function public.get_posts_page(uuid, timestamptz, uuid, integer) to authenticated;

create index if not exists idx_post_likes_post_user
  on public.post_likes(post_id, user_id);
create index if not exists idx_follows_following_follower
  on public.follows(following_id, follower_id);
create index if not exists idx_follows_follower_following
  on public.follows(follower_id, following_id);

revoke all on function public.create_chat_group(text, uuid[]) from public, anon;
revoke all on function public.get_mutual_follow_group_candidates() from public, anon;
revoke all on function public.add_chat_group_members(uuid, uuid[]) from public, anon;
revoke all on function public.leave_chat_group(uuid) from public, anon;
revoke all on function public.is_chat_group_member(uuid, uuid) from public, anon;
revoke all on function public.is_chat_group_admin(uuid, uuid) from public, anon;
grant execute on function public.is_chat_group_member(uuid, uuid) to authenticated;
grant execute on function public.is_chat_group_admin(uuid, uuid) to authenticated;


-- Separate private bucket keeps group media access independent from direct chats.
insert into storage.buckets(id, name, public, file_size_limit)
values ('group-chat-media', 'group-chat-media', false, 104857600)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit;

drop policy if exists group_chat_media_select_member on storage.objects;
create policy group_chat_media_select_member
on storage.objects for select to authenticated
using (
  bucket_id = 'group-chat-media'
  and public.is_chat_group_member(((storage.foldername(name))[1])::uuid, auth.uid())
);

drop policy if exists group_chat_media_insert_member on storage.objects;
create policy group_chat_media_insert_member
on storage.objects for insert to authenticated
with check (
  bucket_id = 'group-chat-media'
  and (storage.foldername(name))[2] = auth.uid()::text
  and public.is_chat_group_member(((storage.foldername(name))[1])::uuid, auth.uid())
);

drop policy if exists group_chat_media_delete_unreferenced_upload on storage.objects;
create policy group_chat_media_delete_unreferenced_upload
on storage.objects for delete to authenticated
using (
  bucket_id = 'group-chat-media'
  and (storage.foldername(name))[2] = auth.uid()::text
  and public.is_chat_group_member(((storage.foldername(name))[1])::uuid, auth.uid())
  and not exists (
    select 1 from public.chat_group_messages gm
    where gm.media_path = storage.objects.name
  )
);

-- Direct-message delete permission must include SQL table privileges as well as RLS.
grant delete on public.messages to authenticated;
alter table public.messages replica identity full;
alter table public.chat_group_messages replica identity full;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'chat_group_messages'
    ) then
      alter publication supabase_realtime add table public.chat_group_messages;
    end if;
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'messages'
    ) then
      alter publication supabase_realtime add table public.messages;
    end if;
  end if;
end $$;
