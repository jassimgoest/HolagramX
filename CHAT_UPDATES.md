# HolagramX chat improvements

This update keeps the existing Flutter + Supabase architecture and improves the current chat implementation.

## Included changes

- The inbox no longer downloads every message from every conversation just to find each latest preview. It requests the latest message per conversation in small batches.
- User search uses separate `ilike` filters for full name and username, then merges duplicate profiles.
- Inbox realtime events update known contacts directly instead of making extra profile/conversation/message queries for every message.
- Realtime messages are cached only for conversations that have been opened, preventing background inbox traffic from filling the in-memory message cache.
- Message IDs are tracked in sets per conversation to avoid repeated linear scans when de-duplicating realtime and fetched messages.
- Out-of-order realtime events cannot replace a newer conversation preview.
- Search is debounced, stale results are ignored, and search failures have a clear UI state.
- The chat list and message bubbles have a refreshed dark / Electric Mint visual treatment.
- Chat image selection now constrains image dimensions and quality; displayed images use decode sizing and can be opened in a zoomable viewer.
- Navigation explicitly owns and initializes the post/chat controllers, and the post controller avoids notifying listeners after disposal.

## Supabase database indexes

The file `supabase/migrations/20261222_chat_performance_indexes.sql` adds indexes for the message timeline and conversation inbox lookups.

Run that SQL migration in the Supabase SQL Editor (or your normal migration process). It is not applied automatically by the Flutter app.

## Important limits of this archive review

The ZIP did not include the Supabase SQL schema, RLS policies, or the `get_or_create_conversation` function definition. The Flutter code continues to use the existing table and RPC names, but those server-side policies and function behavior cannot be verified from this archive alone.

A Flutter/Dart SDK was not available in the inspection environment, so `flutter analyze` and an Android build could not be run here. Run the validation commands below on the development machine after extracting the updated ZIP:

```powershell
flutter pub get
dart format lib
flutter analyze
flutter test
```

## Delete a sent message or photo for everyone

- Long-press one of your own message bubbles and choose **Delete for everyone**.
- The message row is deleted from Supabase, so it disappears for both participants when Realtime delivers the delete event.
- If the message contains chat media, the app also attempts to remove the uploaded file from the private `chat-media` bucket.
- Incoming delete events are handled by the single inbox Realtime channel; per-conversation duplicate channels were removed to reduce channel buildup.

### Required Supabase migration

Before testing this feature with two accounts, apply:

`supabase/migrations/20261222_delete_chat_messages_for_everyone.sql`

It adds sender-only message-delete permission and sender-owned `chat-media` cleanup permission. The app cannot apply this SQL automatically. Existing Supabase table definitions, SELECT/INSERT policies, bucket privacy settings, and project Realtime configuration still need to be checked in the actual Supabase project.

### Important release checks

This archive is a code update, not a verified production release. The supplied project ZIP does not contain the complete Supabase schema or RLS policy set, and this environment does not have Flutter/Dart installed to run `flutter analyze`, tests, or an Android build. After applying the migration, validate with two separate test accounts and run:

```powershell
flutter pub get
dart format lib
flutter analyze
flutter test
flutter build apk --release
```

Test message/photo sending, deletion from both devices, offline/reconnect behavior, account switching, and Storage cleanup before distributing the app.
