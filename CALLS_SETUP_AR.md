# إعداد الاتصال الصوتي والمرئي في HolagramX

هذا الملف يشرح الإعداد الأساسي لخدمة LiveKit والاتصال الفردي. للتحديث الجديد الذي يضيف تصغير المكالمة ومكالمات الكروبات، اتبع أيضاً `CALLS_GROUP_UPGRADE_AR.md`. لا تستخدم رقم إصدار قديم عند إنشاء APK جديد.

## 1. تحديث حزم Flutter

من PowerShell داخل مجلد المشروع:

```powershell
flutter pub get
flutter analyze
```

أمر `pub get` ينشئ/يحدّث `pubspec.lock` للحزم الجديدة. لا تحذف مجلد `third_party/video_thumbnail` لأنه مستخدم في المشروع.

## 2. إنشاء خدمة LiveKit

أنشئ مشروع LiveKit Cloud، ثم خذ القيم الثلاث من إعدادات المشروع:

- `LIVEKIT_URL` ويكون رابط WebSocket مثل `wss://...livekit.cloud`.
- `LIVEKIT_API_KEY`.
- `LIVEKIT_API_SECRET`.

لا تضع `LIVEKIT_API_SECRET` في Flutter أو `env.json` أو GitHub. مكانه حصراً في Supabase Secrets.

## 3. إضافة جدول المكالمات إلى Supabase

افتح Supabase Dashboard ثم SQL Editor، والصق محتوى الملف:

`supabase/migrations/20261231_voice_video_calls.sql`

نفّذ الاستعلام مرة واحدة. هذا يضيف جدول `calls` وسياسة قراءة للمشاركين ودالة إنشاء مكالمة مباشرة، ولا يغيّر جداول الرسائل الحالية.

## 4. حفظ مفاتيح LiveKit في Supabase

```powershell
npx supabase secrets set LIVEKIT_URL="wss://YOUR_PROJECT.livekit.cloud" LIVEKIT_API_KEY="YOUR_API_KEY" LIVEKIT_API_SECRET="YOUR_API_SECRET" --project-ref lqltxlwdryykvccwriul
```

بدّل القيم النصية بقيم مشروعك. لا تغيّر أو تحذف أسرار Firebase الموجودة حالياً؛ دالة الإشعارات ما زالت تحتاجها.

## 5. نشر وظائف Supabase

```powershell
npx supabase functions deploy call-control --project-ref lqltxlwdryykvccwriul
npx supabase functions deploy send-message-notification --project-ref lqltxlwdryykvccwriul
```

الأولى تنشئ المكالمة وتتحقق من المشاركين وتصدر LiveKit tokens قصيرة الصلاحية. الثانية تحتفظ بإشعارات الرسائل وتضيف إشعار المكالمة الواردة. لا تنشر `call-control` قبل تشغيل SQL وإضافة أسرار LiveKit.

## 6. إعداد Android وiOS

- وافق على الإشعارات عند أول تشغيل.
- وافق على إذن الشاشة الكاملة للمكالمات في Android 14+ إذا طلبه النظام.
- وافق على المايك عند الاتصال الصوتي، وعلى المايك والكاميرا عند الاتصال المرئي.
- بعض أجهزة Android قد تؤخر إشعارات الخلفية بسبب توفير البطارية؛ اسمح للتطبيق بالعمل في الخلفية عند اختبار وصول المكالمات.
- إيقاف التطبيق إيقافاً إجبارياً من إعدادات Android يختلف عن إبعاده من قائمة التطبيقات، وقد يمنع النظام وصول إشعارات الخلفية إلى أن يفتح المستخدم التطبيق مجدداً.
- أُضيف إعداد FID إلى `Info.plist` كذلك، لكن استقبال اتصال iOS عندما يكون التطبيق مغلقاً تماماً يحتاج إعداد PushKit وVoIP APNs token وشهادة/مفتاح APNs وإرسال VoIP push من الخادم. هذا المسار غير مكتمل في هذا التسليم؛ واجهة iOS داخل التطبيق تعمل عند وصول الحالة عبر Realtime، لكن لا تعتبر مكالمة iOS بالخلفية أو بعد الإنهاء جاهزة قبل استكمال PushKit.

## 7. تشغيل واختبار Android

```powershell
flutter run --dart-define-from-file=env.json
```

اختبر على جهازين فعليين وبحسابين منفصلين:

1. اتصال صوتي ثم إغلاق المكالمة من الطرفين.
2. اتصال فيديو ثم إيقاف/تشغيل الكاميرا والمايك.
3. رفض المكالمة، وإلغاء الاتصال من المتصل، وتركه حتى ينتهي الرنين.
4. وصول مكالمة بينما التطبيق مفتوح على تبويب آخر.
5. وصول مكالمة والتطبيق بالخلفية والشاشة مقفلة.
6. قبول المكالمة من شاشة النظام ثم التأكد أن شاشة HolagramX تنفتح حتى لو التطبيق احتاج إعادة تشغيل.
7. تجربة الانتقال بين Wi-Fi وبيانات الهاتف.

فعّلنا في LiveKit `adaptiveStream` و`dynacast` و`simulcast` و`FlexFEC` لتقليل استهلاك الشبكة وتحسين التكيّف والاستعادة. هذا يحسن التجربة لكنه لا يضمن صوتاً/صورة بلا تقطيع إذا انقطع الإنترنت فعلياً أو كانت الشبكة غير قادرة على حمل الصوت.

## 8. إصدار التطبيق

الإصدار الموجود في هذه الحزمة يبقى `1.1.4+3`. لا تنشره بنفس رقم البناء. بعد نجاح اختبارات الجهازين، زد رقم الإصدار/البناء في `pubspec.yaml`، ثم ابنِ APK جديداً وحدّث سجل `app_releases` في Supabase ورابط GitHub Release.
