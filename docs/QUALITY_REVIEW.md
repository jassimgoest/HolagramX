# HolagramX quality review — 23 December 2026

## Delivered in this maintenance pass

### Group messaging
- Separate group-chat feature with group list, creation, multi-select of mutual followers, text/image/video messages, member listing, add members, leave group, and ownership handoff.
- Replaced the Explore placeholder with searchable people and post discovery.
- Group message history uses compound keyset pagination `(created_at, id)`.
- Group Realtime listener refreshes the group timeline without changing the direct-chat schema.
- Group media uses a private `group-chat-media` Storage bucket.

### Server-side security
- Group creation and member additions use security-definer RPCs; clients cannot directly insert into the group or membership tables.
- Every selected member is checked against both directions in `follows`: creator follows member AND member follows creator.
- Group membership RLS protects group rows, member lists, and messages.
- Group media Storage policies require membership for reads and uploader identity for uploads.
- Only the current group creator can add members. If the owner leaves, ownership transfers to an existing member or the group is removed if empty.
- Added SQL `DELETE` grant for direct messages alongside sender/participant RLS.

### Direct chat
- Replaced the per-conversation latest-message/profile query pattern with `get_direct_chat_inbox`.
- Changed history pagination from timestamp-only to a compound `(created_at, id)` cursor.
- Added per-conversation message revision listenables to avoid rebuilding the message list for unrelated controller changes.
- Stabilized direct video preview dimensions to reduce scrolling jumps.

### Feed
- Replaced client-side loading of all like/follow relationship rows with `get_posts_page`, which returns aggregate counts and current-user state. Home feed pagination is keyset-based; profile screens use `get_profile_stats` for aggregate follow counts and currently request up to 1,000 posts (profile-specific incremental UI remains future work).
- Feed pagination uses a compound `(created_at, id)` cursor.
- Added request-generation protection against stale refresh/load-more races.

## Required Supabase migration

Apply `supabase/migrations/20261223_group_chat_and_security.sql` after the existing migrations. It depends on the existing project tables and assumes UUID IDs for users, posts, conversations, messages, and groups. Review it against the actual Supabase schema before execution.

## Known gaps
- Group avatar/name editing, removing members, deleting group messages, unread counts, and typing indicators are not implemented.
- No fully synchronized offline message cache/queue has been added. Drift is not yet the source of truth for chats.
- Group video playback is functional but intentionally minimal.
- Existing RLS and Storage policies for direct chat, posts, follows, and profiles still need verification against the live Supabase project.

## Validation status
The ZIP source was edited and inspected. This environment does not contain Flutter/Dart SDK or a connected Supabase project, so `dart format`, `flutter analyze`, `flutter test`, Android/iOS builds, SQL execution, and two-account realtime/security tests were not run. Do not treat this as release certification.
