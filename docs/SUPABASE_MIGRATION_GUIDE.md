# Supabase migration guide

Run the migrations against the same Supabase project used by the HolagramX app.

## Order

1. Apply the existing migrations in chronological order.
2. Apply `supabase/migrations/20261223_feed_and_chat_pagination_indexes.sql` if it has not already been applied.
3. Apply `supabase/migrations/20261223_group_chat_and_security.sql`.
4. Apply `supabase/migrations/20261223_account_privacy_and_password_recovery.sql`.
5. Apply `supabase/migrations/20261224_follow_lists.sql` (followers / following lists).
6. Apply `supabase/migrations/20261225_pulse_short_videos.sql` (Pulse short videos).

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


## Account privacy and password recovery

Apply `supabase/migrations/20261223_account_privacy_and_password_recovery.sql`
after the existing group-chat migration.

This migration:
- Adds `profiles.is_private` (existing accounts remain public by default).
- Adds `can_view_profile_content(uuid)`, which permits private posts only to
  the owner or when both accounts follow each other.
- Adds a restrictive `posts` SELECT policy so older permissive policies cannot
  bypass the private-account rule.
- Makes the `post-media` Storage bucket private and adds owner-write and
  visibility policies. The Flutter repository now requests signed media URLs.
- Creates a private rate-limit table and service-role-only RPCs for password
  reset requests.

The profile header remains discoverable; the private rule protects the posts
and their media. A one-way follow is not enough to see private posts. Both
accounts must follow each other.

### Deploy password reset Edge Function

From the project root, after linking the Supabase project with the Supabase CLI:

```powershell
supabase functions deploy request-password-reset
```

Set a strong, random pepper as a Supabase Function secret:

```powershell
supabase secrets set RESET_RATE_LIMIT_PEPPER=REPLACE_WITH_A_RANDOM_SECRET
```

The function uses Supabase's server-side `SUPABASE_SERVICE_ROLE_KEY` secret
provided to the Edge Function runtime. Never add that key to Flutter, `env.json`,
GitHub, or any client app.

The fourth reset request is accepted. Further requests for that email are
blocked for 24 hours. The Edge Function returns a generic response so the app
does not reveal whether an email address is registered. The limiter is cleared
after a successful password reset.

### Configure Supabase Auth redirects and email expiry

In Supabase Dashboard:
1. Open Authentication -> URL Configuration.
2. Add `holagramx://reset-password` to the allowed Redirect URLs.
3. Open the email/OTP settings and set the email link/OTP expiry to `3600`
   seconds (60 minutes).
4. Confirm the password recovery email template uses the Supabase recovery
   link (`{{ .ConfirmationURL }}`) and that SMTP/email delivery is configured.

The Android manifest and iOS URL scheme are configured in this project for
`holagramx://reset-password`.

### Verify before release

Use two accounts, A and B:
- With A and B both following each other, B can view A's private posts.
- If only A follows B, A cannot view B's private posts.
- If neither follows the other, B's private posts and post media are not
  returned to A.
- Public accounts remain visible as before.
- Toggle a private account back to public and verify its posts become visible.
- Test post image and video playback after the `post-media` bucket becomes
  private; the app now uses signed URLs with a 60-minute lifetime.

Password recovery:
- Request a reset for a registered email and confirm the email link opens
  HolagramX and shows the new-password screen.
- Confirm an unknown email receives the same generic app response.
- Confirm the fourth request is accepted and subsequent requests are blocked
  for 24 hours.
- Confirm a successful password change clears the rate limit.
- Test an expired link and verify Supabase rejects it.

Do not mark this feature complete until the SQL migration is applied, the Edge
Function is deployed, the Auth redirect is allow-listed, and the above tests
pass against the live Supabase project.
