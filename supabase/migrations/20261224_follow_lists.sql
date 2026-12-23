-- Followers / following lists for a profile.
--
-- Private accounts: only the owner and accepted followers may see the lists,
-- the same rule as posts (public.can_view_profile_content).

create or replace function public.get_profile_follow_list(
  p_profile_id uuid,
  p_kind text,
  p_limit integer default 30,
  p_offset integer default 0
)
returns table (
  id uuid,
  full_name text,
  username text,
  avatar_url text,
  is_following boolean,
  is_requested boolean,
  is_me boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    p.id,
    p.full_name,
    p.username,
    p.avatar_url,
    exists (
      select 1 from public.follows mine
      where mine.follower_id = auth.uid()
        and mine.following_id = p.id
    ) as is_following,
    exists (
      select 1 from public.follow_requests fr
      where fr.requester_id = auth.uid()
        and fr.target_user_id = p.id
        and fr.status = 'pending'
    ) as is_requested,
    (p.id = auth.uid()) as is_me
  from public.follows f
  join public.profiles p
    on p.id = case when p_kind = 'followers' then f.follower_id
                   else f.following_id end
  where p_kind in ('followers', 'following')
    and public.can_view_profile_content(p_profile_id)
    and case when p_kind = 'followers' then f.following_id = p_profile_id
             else f.follower_id = p_profile_id end
  order by lower(coalesce(nullif(p.username, ''), p.full_name, '')), p.id
  limit least(greatest(coalesce(p_limit, 30), 1), 100)
  offset greatest(coalesce(p_offset, 0), 0);
$$;

revoke all on function public.get_profile_follow_list(uuid, text, integer, integer)
  from public, anon;
grant execute on function public.get_profile_follow_list(uuid, text, integer, integer)
  to authenticated;
