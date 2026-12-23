# Stability and performance pass

## Fixed
- **Profile / feed freeze**: media URLs were signed with one request per post, all at once (up to 1,000 on a profile). They are now signed in batches of 6, reused for 45 minutes, and a post whose media fails to sign is still shown instead of failing the whole page. Reusing URLs also stops images from being downloaded again on every refresh.
- **Memory and jank**: images are decoded at screen / thumbnail size (`cacheWidth`) instead of full camera resolution in the feed, profile grids and post dialogs.
- **Feed**: a `GlobalKey` was created and kept for every post; only the post that Explore/Profile asked to scroll to gets one now. Deleting a post removes it locally instead of reloading the whole feed.
- **Load-more storm**: after a failed "load more" request the feed retried on every scroll event. It now waits 5 seconds before trying again.
- **Missed messages**: if the Realtime connection dropped and came back, messages sent in between never appeared. The inbox and the open chats are now re-synced on reconnect.
- **Crash**: `setState` could run after the chat video player screen was closed (`chat_page.dart`).
- **Startup**: a missing `SUPABASE_URL` / key now shows a readable screen instead of crashing.

## Not changed (your decision)
- `flutter_webrtc`, `flutter_callkit_incoming`, `firebase_core` and `firebase_messaging` are in `pubspec.yaml` but not imported anywhere in `lib/`. They add build time, APK size and native setup. Remove them until calls / push notifications are built.
- Profile screens still request up to 1,000 posts at once. Add paging to the profile grid next.

## Validation
Edited files were parsed with the Dart SDK (no syntax errors). `flutter analyze`, `flutter test`, a device build and a two-account Realtime test were not run here.

## Merged with the reviewed profile paging
- Other users' profiles load 20 posts at a time and only request media after the server confirms the viewer may see the posts.
- `PostRepository.fetchPosts` defaults to 20 posts; the own-profile screen still asks for 1,000 explicitly.
