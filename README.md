# SAWT | صَوْت — مشروع Flutter 0.1.2

تطبيق Android عربي لغرف صوتية. هذا الإصدار يحتوي على واجهات التطبيق، غرفة مؤسس تجريبية محلية، تسجيل Google عبر Firebase، تخزين Firestore، واتصال LiveKit من خلال Supabase Edge Function.

> **حالة الاختبار:** تمت مراجعة ملفات المشروع وتوحيد أسماء أسرار Firebase/LiveKit وقواعد Firestore. لم يتم تشغيل Flutter build أو تثبيت APK أو إجراء مكالمة صوتية فعلية في بيئة إعداد هذا الملف. اختبار `GET /functions/v1/sawt-api` يثبت أن الوظيفة تستجيب فقط؛ ولا يثبت وحده صحة أسرار Firebase أو اتصال LiveKit.

## معلومات المشروع الحالية

- Android package name: `com.sawt.sawt`
- Firebase Project ID: `sawt-5b5e8`
- Firebase Android App ID: `1:836594297629:android:a7188d8080241f6e650ff4`
- Firebase Sender ID / Project number: `836594297629`
- Supabase Project Ref: `pbqhnknxcpqsvuyyjnmi`
- Supabase project URL: `https://pbqhnknxcpqsvuyyjnmi.supabase.co`
- Supabase Edge Function URL: `https://pbqhnknxcpqsvuyyjnmi.supabase.co/functions/v1/sawt-api`
- LiveKit WebSocket URL: `wss://sawt-j36lv9sf.livekit.cloud`

هذه المعرفات وروابط الخدمات ليست بديلاً عن الأسرار الخاصة. لا تضع LiveKit API Secret أو Firebase Service Account JSON داخل ملفات Flutter أو GitHub repository.

## مكونات المشروع

- `lib/main.dart`: واجهات التطبيق، Google sign-in، ملفات المستخدمين، الرسائل واتصال LiveKit.
- `assets/rooms/`: خلفيات الغرف الست.
- `supabase/functions/sawt-api/index.ts`: API موثوق يتحقق من Firebase ID tokens ويصدر رموز LiveKit ويعالج شراء الغرف وموافقة المتحدثين.
- `supabase/config.toml`: إعداد `verify_jwt = false` لوظيفة `sawt-api`؛ لأن الدالة تتحقق من Firebase ID token بنفسها.
- `firestore.rules`: قواعد Firestore تمنع العميل من تعديل الأرصدة والغرف مباشرة.
- `.github/workflows/build-apk.yml`: بناء APK تجريبي عبر GitHub Actions.
- `.github/workflows/deploy-supabase.yml`: نشر Edge Function عبر GitHub Actions عند توفير أسرار النشر.

## 1) إعداد Firebase

1. في Firebase Console، استخدم المشروع `sawt-5b5e8` وتطبيق Android المسجل بالمعرّف `com.sawt.sawt`.
2. Authentication → Sign-in method: فعّل Google. الكود يستخدم `google_sign_in` مع `serverClientId`، لذلك نحتاج **Web OAuth Client ID** في أسرار GitHub أدناه.
3. Cloud Firestore: أنشئ قاعدة البيانات Standard edition، `(default)`، في `eur3 (Europe)`، وابدأ في Production mode.
4. افتح Firestore → Rules، واستبدل القواعد بمحتويات ملف `firestore.rules` ثم اضغط Publish.
5. لا تنشئ مستند `test-user` يدوياً. عند أول تسجيل دخول ناجح من التطبيق، تنشئ `ProfileService.ensure()` المستند `profiles/{Firebase UID}` برصيد صفر تلقائياً.
6. Realtime Database التي ربما أُنشئت أثناء الإعداد ليست مستخدمة في هذا المشروع؛ التخزين الأساسي هنا Cloud Firestore.

### SHA-1 لتسجيل Google

- Workflow البناء يطبع SHA-1 لشهادة debug keystore الثابتة في سجل التشغيل.
- بعد أول تشغيل ناجح للبناء، انسخ سطر `SHA1` من سجل GitHub Actions.
- Firebase → Project settings → Your apps → Android app → Add fingerprint، وأضف SHA-1.
- أعد بناء APK بعد حفظ البصمة. هذا التوقيع مخصص للاختبار، وليس مفتاح إصدار Google Play.

### أسرار GitHub اللازمة لبناء نسخة مرتبطة بالخدمات

في GitHub repository → Settings → Secrets and variables → Actions، أنشئ الأسماء التالية:

| Secret name | القيمة |
|---|---|
| `SAWT_FIREBASE_API_KEY` | `current_key` من إعداد تطبيق Android في Firebase |
| `SAWT_FIREBASE_APP_ID` | `mobilesdk_app_id` لتطبيق Android |
| `SAWT_FIREBASE_SENDER_ID` | `836594297629` |
| `SAWT_FIREBASE_PROJECT_ID` | `sawt-5b5e8` |
| `SAWT_GOOGLE_WEB_CLIENT_ID` | Web OAuth Client ID من إعداد موفر Google في Firebase |
| `SAWT_API_BASE_URL` | `https://pbqhnknxcpqsvuyyjnmi.supabase.co/functions/v1/sawt-api` |
| `SAWT_SUPABASE_PUBLISHABLE_KEY` | Publishable key من Supabase → Project Settings / API Keys |

مفتاح Firebase API وSupabase Publishable key مصممان للاستخدام في العميل؛ لكن لا تضع **Firebase Service Account private key** أو **LiveKit API Secret** هنا. لا يحتاج بناء Android في هذا المشروع إلى `google-services.json` لأنه يهيّئ Firebase من `FirebaseOptions`، ويُمرّر Web OAuth Client ID إلى `google_sign_in` عبر `serverClientId`.

## 2) إعداد Supabase Edge Function

اسم الوظيفة يجب أن يكون `sawt-api`، والمسار النهائي:

`https://pbqhnknxcpqsvuyyjnmi.supabase.co/functions/v1/sawt-api`

في Supabase → Edge Functions → Secrets، احتفظ بالأسرار بهذه الأسماء:

| Secret name | القيمة |
|---|---|
| `LIVEKIT_API_KEY` | API Key من مشروع LiveKit نفسه |
| `LIVEKIT_API_SECRET` | API Secret المقابل لنفس API Key |
| `LIVEKIT_URL` | `wss://sawt-j36lv9sf.livekit.cloud` |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | محتويات ملف Service Account JSON كاملاً |
| `FIREBASE_PROJECT_ID` | `sawt-5b5e8` (اختياري؛ يمكن للدالة قراءته من JSON تلقائياً) |

تأكد أن LiveKit API Key وAPI Secret من **المفتاح الجديد نفسه**. إذا سبق ظهور Secret في لقطة شاشة، ألغِ ذلك المفتاح واستخدم مفتاحاً جديداً.

في إعدادات وظيفة `sawt-api`، اترك **Verify JWT with legacy secret = OFF**. بوابة Supabase لا تتحقق من Firebase tokens؛ الدالة نفسها تتحقق من توقيع Firebase ID token وحقول `aud` و`iss` و`exp` قبل تنفيذ أي أمر.

يمكن نشر نسخة الخادم من محرر Supabase مباشرة أو باستخدام Workflow نشر Supabase. لا يحتوي مستودع GitHub على ملف Service Account JSON ولا على أسرار LiveKit.

### ملاحظة حساب الخدمة

يجب أن يكون ملف Service Account تابعاً للمشروع `sawt-5b5e8` ويحتوي `project_id`, `client_email`, `private_key_id`, و`private_key`. إذا أعادت الوظيفة خطأ صلاحيات من Firestore (403)، راجع صلاحيات حساب الخدمة في Google Cloud IAM ومنحه دور الوصول اللازم إلى Firestore/Datastore.

### اختبار الخدمة

افتح رابط الوظيفة الأساسي في المتصفح بطلب GET. يجب أن يعيد JSON فيه `status: "ok"`. هذا اختبار صحة المسار فقط؛ طلبات `token` و`purchase-room` تحتاج Firebase ID token صالحاً، وطلب `token` يحتاج مستند غرفة موجوداً في Firestore.

## 3) بناء APK عبر الهاتف باستخدام GitHub

1. أنشئ GitHub repository باسم `SAWT` واجعله Private.
2. فك ضغط هذا الأرشيف على الهاتف، وافتح مجلد `SAWT` الداخلي.
3. ارفع **محتويات المجلد إلى جذر المستودع** مع الحفاظ على المجلدات، خصوصاً `.github/workflows`. لا ترفع الملف المضغوط فقط.
4. أضف GitHub Actions secrets المذكورة في قسم Firebase، ثم افتح Actions.
5. اختر `SAWT Android APK` واضغط Run workflow.
6. عند نجاح التشغيل، افتح Artifact باسم `SAWT-Android-APK-test-signed` ونزّل APK.
7. ثبّت APK على هاتف Android. إذا لم تضف إعدادات Firebase في GitHub Secrets، فسيُبنى التطبيق بوضع المعاينة المحلية فقط.

هذا APK موقّع بمفتاح debug ثابت للاختبار والتثبيت التجريبي. لا تستخدمه للنشر العام على Google Play؛ يلزم لاحقاً إعداد مفتاح إصدار خاص ومحفوظ بأمان.

## 4) ما الذي يعمل وما الذي لم يكتمل؟

### داخل التطبيق

- واجهة عربية وخلفيات الغرف الست.
- غرفة المؤسس التجريبية المحلية؛ لا تحتاج تسجيل دخول ولا تستهلك SAW.
- تسجيل Google عبر Firebase عند إدخال إعدادات Firebase الصحيحة.
- إنشاء profile تلقائياً عند أول تسجيل ناجح.
- قراءة الغرف والرسائل وطلبات التحدث من Firestore.
- اتصال LiveKit الحقيقي للغرف التي لها مستند Firestore صالح، عندما تكون إعدادات Firebase وSupabase/LiveKit مكتملة.
- رموز المستمع لا تسمح بنشر الصوت أو بيانات LiveKit؛ المتحدث يحصل على صلاحية النشر بعد تسجيله في `speakerUids`.

### قيود النسخة الحالية

- غرفة المؤسس التجريبية محلية فقط؛ لا تنشئ غرفة عامة ولا تبث صوتاً.
- رصيد الحساب الجديد يبدأ بـ `0 SAW`، وسعر الغرفة `7,000 SAW`. لا يوجد حتى الآن نظام مكافآت/شحن آمن لإضافة الرصيد؛ لذلك شراء الغرف الحقيقي سيظل مرفوضاً حتى يتم تمويل الرصيد من آلية إدارية موثوقة.
- للقيام باختبار صوت حقيقي قبل اكتمال نظام الاقتصاد، يلزم إنشاء غرفة اختبار في Firestore بعد وجود حساب مستخدم حقيقي، أو إضافة مسار إداري آمن مخصص للاختبار. لا تستخدم `test-user` كـ UID.
- التحقق من أعداد المشاركين يتم عند إصدار الرمز، مع حد إجمالي للغرفة قدره 95. فحص العدد عند الانضمام ليس حجزاً ذرياً في LiveKit، لذلك يحتاج اختبار ضغط/آلية حجز مقاعد قبل الإطلاق العام لضمان 5 متحدثين و90 مستمعاً تحت الانضمامات المتزامنة.
- لا توجد حتى الآن رسائل خاصة أو هدايا أو مكافآت يومية أو متجر عملات.

## 5) أمان مهم

- لا تضع `LIVEKIT_API_SECRET` أو ملف Firebase Service Account داخل `lib/` أو `assets/` أو GitHub repository.
- لا ترسل مفاتيح أو صوراً تظهر الأسرار.
- لا تفعّل Firebase Test mode.
- لا تفتح صلاحيات كتابة ملف المستخدم أو الغرف أو الرصيد للعميل. قواعد Firestore في `firestore.rules` تحصر هذه العمليات.
- الخادم يتحقق من Firebase ID token بنفسه قبل إصدار رمز LiveKit.

## ملاحظة خاصة بإعداد Firebase في هذا الإصدار

هذا الإصدار يهيئ Firebase من `FirebaseOptions` عبر متغيرات `--dart-define` في GitHub Actions، ولا يحتاج إلى إضافة `google-services.json` إلى `android/app`. راجع `FIREBASE-SETUP-AR.md` لمعرفة ربط كل قيمة باسم GitHub Secret الصحيح.
