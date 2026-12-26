-- Pulse: short vertical videos.
--
-- Creates the pulses + pulse_likes tables, the private `pulse-media` bucket,
-- RLS (same visibility rule as posts: public.can_view_profile_content), a
-- paged feed function and two extra performance indexes.
-- Run it once in the Supabase SQL Editor (paste the SQL, not the file name).

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table if not exists public.pulses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  caption text not null default '' check (char_length(caption) <= 500),
  video_path text not null,
  thumbnail_path text,
  duration_ms integer check (duration_ms is null or duration_ms between 0 and 300000),
  width integer,
  height integer,
  likes_count integer not null default 0 check (likes_count >= 0),
  created_at timestamptz not null default now()
);

create index if not exists idx_pulses_created_at_id_desc
  on public.pulses (created_at desc, id desc);

create index if not exists idx_pulses_user_created_at_id_desc
  on public.pulses (user_id, created_at desc, id desc);

create table if not exists public.pulse_likes (
  pulse_id uuid not null references public.pulses (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (pulse_id, user_id)
);

create index if not exists idx_pulse_likes_user
  on public.pulse_likes (user_id);

-- The like counter is kept on the pulse row, so the feed never has to count
-- thousands of like rows.
create or replace function public.pulse_likes_counter()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.pulses
       set likes_count = likes_count + 1
     where id = new.pulse_id;
    return new;
  end if;

  update public.pulses
     set likes_count = greatest(likes_count - 1, 0)
   where id = old.pulse_id;
  return old;
end;
$$;

revoke all on function public.pulse_likes_counter() from public, anon, authenticated;

drop trigger if exists trg_pulse_likes_counter on public.pulse_likes;
create trigger trg_pulse_likes_counter
after insert or delete on public.pulse_likes
for each row execute function public.pulse_likes_counter();

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
alter table public.pulses enable row level security;
alter table public.pulse_likes enable row level security;

drop policy if exists pulses_select_visible on public.pulses;
create policy pulses_select_visible
on public.pulses for select to authenticated
using (public.can_view_profile_content(user_id));

drop policy if exists pulses_insert_own on public.pulses;
create policy pulses_insert_own
on public.pulses for insert to authenticated
with check (user_id = auth.uid());

drop policy if exists pulses_delete_own on public.pulses;
create policy pulses_delete_own
on public.pulses for delete to authenticated
using (user_id = auth.uid());

-- A user only ever reads their own likes ("did I like it?").
drop policy if exists pulse_likes_select_own on public.pulse_likes;
create policy pulse_likes_select_own
on public.pulse_likes for select to authenticated
using (user_id = auth.uid());

drop policy if exists pulse_likes_insert_own on public.pulse_likes;
create policy pulse_likes_insert_own
on public.pulse_likes for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (select 1 from public.pulses p where p.id = pulse_id)
);

drop policy if exists pulse_likes_delete_own on public.pulse_likes;
create policy pulse_likes_delete_own
on public.pulse_likes for delete to authenticated
using (user_id = auth.uid());

grant select, insert, delete on public.pulses to authenticated;
grant select, insert, delete on public.pulse_likes to authenticated;

-- ---------------------------------------------------------------------------
-- Private storage bucket (60 MB per file, videos + their poster image)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('pulse-media', 'pulse-media', false, 62914560)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit;

drop policy if exists pulse_media_select on storage.objects;
create policy pulse_media_select
on storage.objects for select to authenticated
using (
  bucket_id = 'pulse-media'
  and public.can_view_profile_content(((storage.foldername(name))[1])::uuid)
);

drop policy if exists pulse_media_insert_own on storage.objects;
create policy pulse_media_insert_own
on storage.objects for insert to authenticated
with check (
  bucket_id = 'pulse-media'
  and (storage.foldername(name))[1] = auth.uid()::text
);

drop policy if exists pulse_media_delete_own on storage.objects;
create policy pulse_media_delete_own
on storage.objects for delete to authenticated
using (
  bucket_id = 'pulse-media'
  and (storage.foldername(name))[1] = auth.uid()::text
);

-- ---------------------------------------------------------------------------
-- Paged feed. p_user_id = null -> everyone (the Pulse tab); set -> one profile.
-- security invoker: the RLS policies above decide what the caller may see.
-- ---------------------------------------------------------------------------
create or replace function public.get_pulses_page(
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
  avatar_url text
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
    profile.avatar_url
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

-- ---------------------------------------------------------------------------
-- Extra speed for profile post grids
-- ---------------------------------------------------------------------------
create index if not exists idx_posts_user_created_at_id_desc
  on public.posts (user_id, created_at desc, id desc);
