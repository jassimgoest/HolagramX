-- HolagramX chat query performance indexes.
-- Apply this migration in the Supabase SQL Editor or through your migration workflow.

create index if not exists idx_messages_conversation_created_at
  on public.messages (conversation_id, created_at desc);

create index if not exists idx_conversations_user1_created_at
  on public.conversations (user1_id, created_at desc);

create index if not exists idx_conversations_user2_created_at
  on public.conversations (user2_id, created_at desc);
