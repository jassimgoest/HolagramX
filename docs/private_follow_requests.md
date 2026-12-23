# Private account follow requests

HolagramX now supports Instagram-style follow requests:

- Public profiles are followed immediately.
- Private profiles create a pending request.
- The profile owner can accept or decline requests from **Settings → Follow Requests**.
- Accepting creates the normal `follows` relationship. Declining does not.
- Removing an accepted follower removes access to private posts and private post media.
- Account privacy is controlled from **Settings → Private Account**.

## Supabase migration

Apply `supabase/migrations/20261223_instagram_follow_requests.sql` in the Supabase SQL Editor after the existing privacy/password-recovery migration. It creates the follow-request table and RPC functions, and updates `can_view_profile_content` so an accepted follower (one-way follow) can view a private profile.

The migration deliberately leaves the existing password-reset rate-limit objects and private `post-media` bucket policies in place.

## Client files

- `lib/features/posts/data/repositories/post_repository.dart`
- `lib/features/posts/domain/entities/post.dart`
- `lib/features/posts/presentation/controllers/post_controller.dart`
- `lib/features/posts/presentation/screens/home_feed_page.dart`
- `lib/features/profile/presentation/screens/user_profile_page.dart`
- `lib/features/profile/presentation/screens/profile_page.dart`
- `lib/features/profile/presentation/screens/settings_page.dart`
- `lib/features/profile/presentation/screens/follow_requests_page.dart`

After applying the migration, run `flutter pub get`, `dart format lib`, and `flutter analyze`, then test with two accounts (request, accept, decline, unfollow, and private-media access).
