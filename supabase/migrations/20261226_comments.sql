-- Comments for posts and Pulses, with a counter on each post / Pulse.
-- Run once in the Supabase SQL Editor (paste the SQL, not the file name).

alter table public.posts
  add column if not exists comments_count integer not null default 0;

alter table public.pulses
  add column if not exists comments_count integer not null default 0;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table if not exists public.post_comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 500),
  created_at timestamptz not null default now()
);

create table if not exists public.pulse_comments (
  id uuid primary key default gen_random_uuid(),
  pulse_id uuid not null references public.pulses (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 500),
  created_at timestamptz not null default now()
);

create index if not exists idx_post_comments_post_created
  on public.post_comments (post_id, created_at desc, id desc);

create index if not exists idx_pulse_comments_pulse_created
  on public.pulse_comments (pulse_id, created_at desc, id desc);

-- ---------------------------------------------------------------------------
-- Counters kept by triggers (the feed never counts comment rows)
-- ---------------------------------------------------------------------------
create or replace function public.post_comments_counter()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.posts set comments_count = comments_count + 1
     where id = new.post_id;
    return new;
  end if;

  update public.posts set comments_count = greatest(comments_count - 1, 0)
   where id = old.post_id;
  return old;
end;
$$;

create or replace function public.pulse_comments_counter()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.pulses set comments_count = comments_count + 1
     where id = new.pulse_id;
    return new;
  end if;

  update public.pulses set comments_count = greatest(comments_count - 1, 0)
   where id = old.pulse_id;
  return old;
end;
$$;

revoke all on function public.post_comments_counter() from public, anon, authenticated;
revoke all on function public.pulse_comments_counter() from public, anon, authenticated;

drop trigger if exists trg_post_comments_counter on public.post_comments;
create trigger trg_post_comments_counter
after insert or delete on public.post_comments
for each row execute function public.post_comments_counter();

drop trigger if exists trg_pulse_comments_counter on public.pulse_comments;
create trigger trg_pulse_comments_counter
after insert or delete on public.pulse_comments
for each row execute function public.pulse_comments_counter();

-- ---------------------------------------------------------------------------
-- Row level security
-- A comment can be read / written only where the post or Pulse itself is
-- visible to the user (the policies of posts / pulses apply in the sub-query).
-- The author of the post / Pulse may also delete any comment under it.
-- ---------------------------------------------------------------------------
alter table public.post_comments enable row level security;
alter table public.pulse_comments enable row level security;

drop policy if exists post_comments_select on public.post_comments;
create policy post_comments_select
on public.post_comments for select to authenticated
using (exists (select 1 from public.posts p where p.id = post_id));

drop policy if exists post_comments_insert on public.post_comments;
create policy post_comments_insert
on public.post_comments for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (select 1 from public.posts p where p.id = post_id)
);

drop policy if exists post_comments_delete on public.post_comments;
create policy post_comments_delete
on public.post_comments for delete to authenticated
using (
  user_id = auth.uid()
  or exists (
    select 1 from public.posts p
    where p.id = post_id and p.user_id = auth.uid()
  )
);

drop policy if exists pulse_comments_select on public.pulse_comments;
create policy pulse_comments_select
on public.pulse_comments for select to authenticated
using (exists (select 1 from public.pulses p where p.id = pulse_id));

drop policy if exists pulse_comments_insert on public.pulse_comments;
create policy pulse_comments_insert
on public.pulse_comments for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (select 1 from public.pulses p where p.id = pulse_id)
);

drop policy if exists pulse_comments_delete on public.pulse_comments;
create policy pulse_comments_delete
on public.pulse_comments for delete to authenticated
using (
  user_id = auth.uid()
  or exists (
    select 1 from public.pulses p
    where p.id = pulse_id and p.user_id = auth.uid()
  )
);

grant select, insert, delete on public.post_comments to authenticated;
grant select, insert, delete on public.pulse_comments to authenticated;

-- ---------------------------------------------------------------------------
-- One paged function for both kinds, newest first
-- ---------------------------------------------------------------------------
create or replace function public.get_comments_page(
  p_kind text,
  p_target_id uuid,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  user_id uuid,
  body text,
  created_at timestamptz,
  full_name text,
  username text,
  avatar_url text
)
language plpgsql
stable
security invoker
set search_path = public
as $$
#variable_conflict use_column
declare
  v_limit integer := greatest(1, least(coalesce(p_limit, 20), 50));
begin
  if p_kind = 'post' then
    return query
      select c.id, c.user_id, c.body, c.created_at,
             pr.full_name, pr.username, pr.avatar_url
      from public.post_comments c
      join public.profiles pr on pr.id = c.user_id
      where c.post_id = p_target_id
        and (
          p_before_created_at is null
          or c.created_at < p_before_created_at
          or (c.created_at = p_before_created_at and c.id < p_before_id)
        )
      order by c.created_at desc, c.id desc
      limit v_limit;
  elsif p_kind = 'pulse' then
    return query
      select c.id, c.user_id, c.body, c.created_at,
             pr.full_name, pr.username, pr.avatar_url
      from public.pulse_comments c
      join public.profiles pr on pr.id = c.user_id
      where c.pulse_id = p_target_id
        and (
          p_before_created_at is null
          or c.created_at < p_before_created_at
          or (c.created_at = p_before_created_at and c.id < p_before_id)
        )
      order by c.created_at desc, c.id desc
      limit v_limit;
  end if;
end;
$$;

revoke all on function public.get_comments_page(text, uuid, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.get_comments_page(text, uuid, timestamptz, uuid, integer)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Feeds now also return comments_count
-- ---------------------------------------------------------------------------
drop function if exists public.get_posts_page(uuid, timestamptz, uuid, integer);

create function public.get_posts_page(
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
  avatar_url text,
  comments_count integer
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
    profile.avatar_url,
    post.comments_count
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

revoke all on function public.get_posts_page(uuid, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.get_posts_page(uuid, timestamptz, uuid, integer)
  to authenticated;

drop function if exists public.get_pulses_page(uuid, timestamptz, uuid, integer);

create function public.get_pulses_page(
  p_user_id uuid default null,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 10
)
returns table (
  id uuid,
  user_id uuid,
  caption text,
  video_path text,
  thumbnail_path text,
  duration_ms integer,
  width integer,
  height integer,
  created_at timestamptz,
  likes_count integer,
  is_liked boolean,
  full_name text,
  username text,
  avatar_url text,
  comments_count integer
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    pulse.id,
    pulse.user_id,
    pulse.caption,
    pulse.video_path,
    pulse.thumbnail_path,
    pulse.duration_ms,
    pulse.width,
    pulse.height,
    pulse.created_at,
    pulse.likes_count,
    exists (
      select 1 from public.pulse_likes own_like
      where own_like.pulse_id = pulse.id
        and own_like.user_id = auth.uid()
    ),
    profile.full_name,
    profile.username,
    profile.avatar_url,
    pulse.comments_count
  from public.pulses pulse
  join public.profiles profile on profile.id = pulse.user_id
  where (p_user_id is null or pulse.user_id = p_user_id)
    and (
      p_before_created_at is null
      or pulse.created_at < p_before_created_at
      or (pulse.created_at = p_before_created_at and pulse.id < p_before_id)
    )
  order by pulse.created_at desc, pulse.id desc
  limit greatest(1, least(coalesce(p_limit, 10), 50));
$$;

revoke all on function public.get_pulses_page(uuid, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.get_pulses_page(uuid, timestamptz, uuid, integer)
  to authenticated;
