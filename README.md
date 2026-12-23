# HolagramX

HolagramX is a Flutter social application using Supabase for authentication, profiles, posts, follows, direct messaging, and group conversations.

## Requirements

- Flutter SDK compatible with the Dart constraint in `pubspec.yaml`.
- A Supabase project with the application's tables, RLS policies, and Storage buckets configured.

## Configure Supabase

Pass the project URL and the publishable (client-safe) key at run time. Never put a Supabase `service_role` key in the mobile application.

```powershell
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

For release builds, provide the same values through your protected build pipeline. The app intentionally fails fast when these required values are absent.

## Database migrations

Review and apply the SQL files in `supabase/migrations/` to the matching Supabase project. Apply them in chronological order, including `20261223_feed_and_chat_pagination_indexes.sql`, `20261223_group_chat_and_security.sql`, and `20261223_account_privacy_and_password_recovery.sql`. The account/privacy migration adds mutual-follow-only private posts, a private post-media bucket, and password-reset rate limiting. Verify all policies and functions in Supabase before distributing builds.

## Quality checks

Run locally from the project root:

```powershell
flutter pub get
dart format lib test
flutter analyze
flutter test
```

Then build and test on physical Android devices with at least two separate accounts. In particular, verify direct messaging, group creation with mutual-follow users only, attempts to add non-mutual users (must fail server-side), group image/video upload, group realtime, leave/owner handoff, direct image/video upload, delete-for-everyone, account switching, and realtime delivery.

## Project notes

See `docs/QUALITY_REVIEW.md` for changes in the current maintenance pass, known gaps, and validation status. See `docs/SUPABASE_MIGRATION_GUIDE.md` for the exact database migration order, Edge Function deployment, Auth redirect setup, and two-account privacy verification steps.
