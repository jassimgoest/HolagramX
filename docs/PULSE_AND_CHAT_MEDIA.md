# Pulse, chat media and speed

## Pulse (short vertical videos)
- New tab **Pulse** between Home and Messages. Swipe up / down; tap to pause; double-tap to like; speaker button mutes everything.
- Create one from **Create -> Pulse**: choose from the gallery or record, preview, add a caption, publish (up to 90 s / 60 MB).
- After publishing it appears in the author's profile: on your own profile in the second tab (bolt icon), on someone else's profile under the Posts | Pulse switch. Tapping a tile opens a full-screen player at that video.
- Code: `lib/features/pulse/` (data / domain / presentation like the other features). The name is only shown in the tab label, the Create switch, titles and empty-state texts.
- Database: run `supabase/migrations/20261225_pulse_short_videos.sql` first (tables `pulses`, `pulse_likes`, private bucket `pulse-media`, RLS, `get_pulses_page`).
- Smoothness rules: at most 3 players alive (previous, current, next), only current + next are prepared, players pause when the tab is hidden / app in background / a profile is open on top, signed links are cached, the first feed page is 8 videos and more load while you swipe.

## Chat photos and videos
- Photos keep their real shape (no more fixed crop), rounded with a chat tail, time chip on the picture, sharper decoding, no jumping while loading.
- Videos show a poster image with a play button. The player only starts when tapped (full-screen: seek bar, play / pause, mute, replay). Before, every video message created its own player while scrolling.
- Uploads store `<id>_<width>x<height>[T].<ext>` (`T` = poster exists at `<path>.thumb.jpg`). Old messages still work with default shapes.
- Same widgets are used in direct and group chats.

## Speed
- Post photos are now uploaded at max 1600 px / quality 85 (before: up to 3000 px / 92). New posts download several times faster. Old posts keep their size.
- The next two feed photos are preloaded while you read the current one.
- Image links are signed 10 at a time (was 6) and cached.
- Explore, Pulse, Create and Profile are built the first time you open them, so the app starts faster and loads less at launch.
- Extra index `idx_posts_user_created_at_id_desc` for profile grids.

## Needed once
1. `flutter pub get` (new package `video_thumbnail`).
2. Run the two SQL migrations (follow lists, Pulse).
3. iOS: the camera / microphone / photo texts were added to `ios/Runner/Info.plist`.
