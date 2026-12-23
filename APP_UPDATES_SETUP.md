# HolagramX Android in-app updates

1. Create a **public** Supabase Storage bucket named `app-updates`.
2. Upload the APK (for example `holagramx-1.1.1-3.apk`) and copy its public URL.
3. Run `supabase/migrations/20261223_app_releases.sql` in Supabase SQL Editor.
4. Insert release metadata (replace URL and SHA-256):

```sql
insert into public.app_releases
(platform, version, build_number, apk_url, release_notes, force_update, min_supported_version, sha256, is_active)
values
('android', '1.1.1', 3,
 'https://YOUR_PROJECT.supabase.co/storage/v1/object/public/app-updates/holagramx-1.1.1-3.apk',
 'تحسينات واستقرار وإصلاحات', false, '1.1.0', 'REPLACE_WITH_64_CHAR_SHA256', true);
```

Calculate SHA-256 on Windows:
`Get-FileHash .\app-release.apk -Algorithm SHA256`
Paste the 64-character Hash. A NULL hash is supported, but verification is recommended.

Deactivate previous release before inserting the next:
`update public.app_releases set is_active = false where platform = 'android' and is_active = true;`

## Critical signing requirement
The source currently configures `release` to use the Android **debug** signing key. Do not distribute updates until you configure the exact same release signing certificate used for the APK already installed by users. Android rejects an in-place update signed by a different certificate. Keep the keystore/password local and never commit them.

Android may ask the user to allow HolagramX to install unknown apps. The user must approve the Android package installer; updates are not installed silently.
