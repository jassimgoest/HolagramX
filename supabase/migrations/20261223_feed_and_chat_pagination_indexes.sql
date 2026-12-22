-- Deterministic ordering and supporting indexes for paginated feeds and chat history.
-- Safe to apply more than once.

create index if not exists idx_posts_created_at_id_desc
  on public.posts (created_at desc, id desc);

create index if not exists idx_messages_conversation_created_id_desc
  on public.messages (conversation_id, created_at desc, id desc);
