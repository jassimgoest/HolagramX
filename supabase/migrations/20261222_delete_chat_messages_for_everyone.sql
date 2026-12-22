-- Allow a sender to remove their own message for every participant.
-- The participant check prevents deleting rows from unrelated conversations.
drop policy if exists "messages_delete_own_for_everyone" on public.messages;
create policy "messages_delete_own_for_everyone"
on public.messages
for delete
to authenticated
using (
  sender_id = auth.uid()
  and exists (
    select 1
    from public.conversations c
    where c.id = messages.conversation_id
      and (c.user1_id = auth.uid() or c.user2_id = auth.uid())
  )
);

-- Chat media paths are stored as: conversation_id / uploader_user_id / file.
-- A sender can clean up only files they uploaded to the private chat bucket.
drop policy if exists "chat_media_delete_own_uploads" on storage.objects;
create policy "chat_media_delete_own_uploads"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'chat-media'
  and (storage.foldername(name))[2] = auth.uid()::text
);
