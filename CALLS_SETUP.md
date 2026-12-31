# HolagramX Voice & Video Calling Setup

This branch adds one-to-one audio/video calling. It keeps the existing direct/group messaging notification flow and adds a separate `call-control` Edge Function.

## 1. Flutter packages

The project adds these dependencies:

- `livekit_client: ^2.16.0`
- `flutter_callkit_incoming: ^3.1.6`

Run `flutter pub get` from the project root so Flutter regenerates `pubspec.lock` for the new packages.

## 2. Supabase database

Run this migration in the Supabase SQL Editor:

`supabase/migrations/20261231_voice_video_calls.sql`

It creates the `calls` table, participant-only read policy, `create_direct_call` RPC, indexes, and Realtime publication entry.

## 3. LiveKit server

Create a LiveKit Cloud project (or a compatible self-hosted LiveKit server). Copy its WebSocket URL, API key, and API secret. Do not put these values in Flutter, `env.json`, or source control.

Set the secrets in Supabase (replace the placeholders locally):

```powershell
npx supabase secrets set LIVEKIT_URL="wss://YOUR_PROJECT.livekit.cloud" LIVEKIT_API_KEY="YOUR_API_KEY" LIVEKIT_API_SECRET="YOUR_API_SECRET" --project-ref lqltxlwdryykvccwriul
```

The `call-control` Edge Function creates short-lived, participant-scoped LiveKit tokens. The API secret remains on the server.

## 4. Deploy Edge Functions

The call invitation path extends the existing message notification function; deploy both functions:

```powershell
npx supabase functions deploy call-control --project-ref lqltxlwdryykvccwriul
npx supabase functions deploy send-message-notification --project-ref lqltxlwdryykvccwriul
```

`call-control` is configured with JWT verification enabled. Existing Firebase service-account secrets used by `send-message-notification` must remain configured.

## 5. Android and iOS

The Android manifest now includes microphone, camera, network-state, audio-routing, vibration, foreground microphone/camera service, and full-screen-call permissions. The app requests Android's full-screen call permission along with notification setup; the user may need to approve it in Android Settings. Android will also request microphone/camera access when a user starts the corresponding call. On Android 13+, notifications must be allowed. Some manufacturers add battery restrictions that can delay background delivery; exclude HolagramX from battery optimization when reliable incoming-call notifications are required. The CallKit plugin recommends `android:launchMode="singleInstance"` for the main activity; that setting is included.

The iOS plist includes microphone/camera explanations and audio/remote-notification background modes. **iOS incoming CallKit while the app is terminated is not yet fully wired**: production-grade iOS incoming call wake-up requires PushKit registration, an APNs VoIP key, secure token storage, and a VoIP APNs send path. Ordinary FCM data messages are not a substitute for PushKit. Foreground iOS incoming-call UI is supported through Supabase Realtime.

## 6. Local verification

From PowerShell in the project root:

```powershell
flutter pub get
flutter analyze
flutter run --dart-define-from-file=env.json
```

Test with two signed-in accounts on two physical Android devices: voice call, video call, decline, answer, caller hang-up, recipient hang-up, missed call, accepting from the locked-screen/native UI, reopening the app after accepting, switching tabs while ringing, app in background, and screen locked. Also test Wi-Fi to mobile-data changes and weak-network behavior. Force-stopping the app from Android Settings is different from swiping it away; Android may block push delivery until the user opens the app again.

Adaptive Stream, Dynacast, and LiveKit's default forward-error-correction support are enabled to reduce bandwidth/CPU use and improve video resilience. These optimizations cannot guarantee uninterrupted media when the underlying connection is unavailable or extremely unstable.

## 7. Versioning

The incoming ZIP's version remains `1.1.4+3`. Do not publish this call feature as that same build; increment the version/build number when the release is ready and device testing has passed.
