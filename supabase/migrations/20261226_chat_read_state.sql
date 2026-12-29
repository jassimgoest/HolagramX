-- Unread counters and "seen" ticks for direct chats.
-- Run once in the Supabase SQL Editor (paste the SQL, not the file name).

alter table public.messages
  add column if not exists read_at timestamptz;

-- Everything sent before this migration counts as already read, otherwise
-- every old chat would suddenly show as unread.
update public.messages
   set read_at = created_at
 where read_at is null;

create index if not exists idx_messages_unread_by_conversation
  on public.messages (conversation_id, sender_id)
  where read_at is null;

-- Marks everything the other person sent in this chat as read.
-- security definer: the caller never needs an UPDATE policy on messages, and
-- the participant check makes sure only the two people in the chat can use it.
create or replace function public.mark_conversation_read(p_conversation_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_count integer := 0;
begin
  if v_user is null then
    return 0;
  end if;

  if not exists (
    select 1
    from public.conversations c
    where c.id = p_conversation_id
      and (c.user1_id = v_user or c.user2_id = v_user)
  ) then
    return 0;
  end if;

  update public.messages m
     set read_at = now()
   where m.conversation_id = p_conversation_id
     and m.sender_id <> v_user
     and m.read_at is null;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.mark_conversation_read(uuid) from public, anon;
grant execute on function public.mark_conversation_read(uuid) to authenticated;

-- Unread messages per conversation for the signed-in user.
create or replace function public.get_unread_counts()
returns table (
  conversation_id uuid,
  unread_count integer
)
language sql
stable
security invoker
set search_path = public
as $$
  select
    m.conversation_id,
    count(*)::integer
  from public.messages m
  join public.conversations c on c.id = m.conversation_id
  where (c.user1_id = auth.uid() or c.user2_id = auth.uid())
    and m.sender_id <> auth.uid()
    and m.read_at is null
  group by m.conversation_id;
$$;

revoke all on function public.get_unread_counts() from public, anon;
grant execute on function public.get_unread_counts() to authenticated;
