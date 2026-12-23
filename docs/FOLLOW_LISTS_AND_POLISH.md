# Follow lists, image quality and polish

## 1. Followers / Following lists
- Tap **Followers** or **Following** on your profile or on someone else's profile.
- New screen: `features/profile/presentation/screens/follow_list_page.dart` (two tabs, paging, pull-to-refresh, follow / requested / unfollow buttons, opens a profile when tapped).
- Private accounts: the lists are only visible to the owner and accepted followers, the same rule as posts.
- **Run the new migration in Supabase first:** `supabase/migrations/20261224_follow_lists.sql`.
- `ProfilePage` now needs `chatController` (already passed from `MainNavigation`).

## 2. Image quality
- Chat photos were squashed to 4:3: `cacheWidth` and `cacheHeight` were both set. Only the width is set now.
- Thumbnails decode at their real on-screen size (`logical width x devicePixelRatio`) instead of fixed 360 px, with `FilterQuality.medium`.
- Chat and group photos are uploaded at quality 90 / max 2048 px (was 82 / 1920).

## 3. Theme and smoothness
- Cupertino page transitions with swipe-back, tab, dialog, bottom sheet, popup, button and progress themes.
- Chat bubbles no longer draw a blurred shadow each (costly while scrolling); bubble width follows the screen; the keyboard closes when you drag the list.
- New `lib/shared/` helpers: `AppAvatar`, `EmptyView` / `ErrorView` / `LoadingView`, `showAppSnackBar`, `imageCacheWidth`.

## 4. Cleanup
- Removed unused packages `flutter_webrtc`, `flutter_callkit_incoming`, `firebase_core`, `firebase_messaging`. Run `flutter pub get`.

## Not done yet
- Own-profile grid still loads up to 1,000 posts at once.
- Group settings, unread badges and typing indicators in chat.
