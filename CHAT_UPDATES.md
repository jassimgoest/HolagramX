# HolagramX update — 23 December 2026

## Group conversations
- Added a separate group-chat module; existing one-to-one conversations and their schema remain unchanged.
- Added group list, group creation, mutual-follow contact picker, group messages, member list, add-members flow, leave-group flow, and owner handoff.
- Group messages support text, images, and videos. Group media uses a separate private Storage bucket (`group-chat-media`) with a 100 MB object limit.
- Added group message keyset pagination using `(created_at, id)`.
- Added Realtime subscription for group messages.
- Replaced the Explore placeholder with searchable people and post discovery, using the existing feed controller and profile navigation.

## Server-side security
- Group creation and adding members are performed through Supabase RPCs.
- The server validates both follow directions between the acting group creator and every selected member.
- RLS restricts group, member, message, and media reads to group members.
- Only the group creator can add members. Members cannot insert themselves or other users directly into the membership table.
- Group leave is handled by a security-definer RPC; if the owner leaves, ownership is transferred to the earliest admin/member, or the group is deleted if no members remain.
- Group media is private and stored separately from direct-chat media.
- Added `GRANT DELETE` for direct messages in addition to the existing sender/participant RLS policy.

## Direct chat and feed performance
- Direct inbox now uses one indexed SQL RPC instead of profile lookups plus per-conversation latest-message requests.
- Direct-message history uses a compound `(created_at, id)` cursor to avoid skipping records with equal timestamps.
- Chat message timelines use a per-conversation `ValueNotifier`, so unrelated inbox/controller updates no longer rebuild the open message list.
- Home feed pagination uses an indexed SQL RPC with a compound cursor and server-side aggregate fields. Profile screens now use the same post RPC plus `get_profile_stats` instead of downloading every follow/like relationship row. Profile post fetch is currently capped at 1,000 posts; profile-specific incremental UI remains future work.
- Feed refresh generation guards prevent stale page requests from overwriting a newer refresh.
- Direct video preview keeps a stable 16:9 frame to reduce scroll jumps.

## New migration
Apply this migration after the existing migrations:

`supabase/migrations/20261223_group_chat_and_security.sql`

It depends on the existing `profiles`, `follows`, `conversations`, `messages`, `posts`, and `post_likes` tables and their established ID/column types. It creates:
- `chat_groups`
- `chat_group_members`
- `chat_group_messages`
- `get_direct_chat_inbox`
- `get_group_chat_inbox`
- `get_posts_page`
- `get_profile_stats`
- `get_mutual_follow_group_candidates`
- `create_chat_group`
- `add_chat_group_members`
- `leave_chat_group`
- private `group-chat-media` bucket and policies

## Known limitations / verify before release
- Group avatar editing, group title editing, member removal, group message deletion, unread counts, and typing indicators are not included in this pass.
- Group video player is a simple inline player; polish/background playback controls can be expanded later.
- The client has no fully implemented offline chat queue/cache. Drift remains a separate local database and must not be treated as a synchronized chat cache.
- Verify whether the actual Supabase project has the expected UUID column types and existing RLS/Storage policies before applying the migration.
- Run the app with two or more real accounts to verify that non-mutual users are rejected by the RPC even if a client is modified.
- Confirm group-media bucket policies and Realtime publication on the actual Supabase project.

## Validation
This archive was edited and source-reviewed. Flutter/Dart SDK and a live Supabase project are not available in this execution environment, so `dart format`, `flutter analyze`, `flutter test`, APK build, SQL execution, and live two-account tests have not been run. This is a development update, not release certification.
