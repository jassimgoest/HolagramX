# Supabase migration guide

Run the migrations against the same Supabase project used by the HolagramX app.

## Order

1. Apply the existing migrations in chronological order.
2. Apply `supabase/migrations/20261223_feed_and_chat_pagination_indexes.sql` if it has not already been applied.
3. Apply `supabase/migrations/20261223_group_chat_and_security.sql`.

Do not paste the filename into SQL Editor. Open the `.sql` file, copy its entire contents, and paste the SQL itself into a new Supabase SQL Editor query.

## What the new migration creates

- Group tables: `chat_groups`, `chat_group_members`, `chat_group_messages`.
- Group RPCs: `create_chat_group`, `get_mutual_follow_group_candidates`, `add_chat_group_members`, `leave_chat_group`.
- Optimized data RPCs: `get_direct_chat_inbox`, `get_group_chat_inbox`, `get_posts_page`, `get_profile_stats`.
- RLS policies and membership-check helper functions.
- Private Storage bucket `group-chat-media` (100 MB per object) and member-only read/upload policies.
- Realtime publication membership for `chat_group_messages` and `messages`.
- Direct-message DELETE table privilege, in addition to the existing RLS delete policy.

## Verify the mutual-follow rule

Use two test accounts:

- Account A follows Account B, and Account B follows Account A: B should appear in A's group-member picker.
- Account A follows Account C, but C does not follow A: C must not appear.
- If a client is modified to submit C's ID directly to the group RPC, the server must reject the request.
- Repeat the check when adding a member to an existing group. The server checks both follow directions again.

## Verify messaging

- Create a group with at least one eligible member.
- Send text, photo, and video from one account.
- Confirm another member receives the messages through Realtime and can open the private media.
- Load older group messages by scrolling to the top.
- Leave as a non-owner, then leave as the owner and verify ownership transfer (or group removal if no other members remain).

## Important

The migration assumes the existing project uses UUID IDs and the columns `profiles.id`, `follows.follower_id`, `follows.following_id`, `conversations.user1_id`, `conversations.user2_id`, `messages.conversation_id`, `posts.id`, and `post_likes.post_id`.

Review these assumptions against the live schema before running. Do not use a Supabase `service_role` key in the Flutter app. The migration must be run in the Supabase SQL Editor or through the project's trusted migration workflow.
