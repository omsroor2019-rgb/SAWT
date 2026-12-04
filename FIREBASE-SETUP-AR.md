# إعداد Firebase لمشروع SAWT عبر GitHub Secrets

## تنبيه مهم

هذه النسخة من SAWT **لا تحتاج إلى وضع `google-services.json` داخل `android/app/`**. ملف `lib/main.dart` يهيّئ Firebase مباشرة باستخدام `Firebase.initializeApp(options: FirebaseOptions(...))`، ويقرأ القيم من متغيرات البناء `--dart-define`. كما أن GitHub Actions ينشئ هيكل Android أثناء البناء؛ ولا يطبّق Google Services Gradle plugin.

لذلك لا تنسخ ملف `google-services.json` إلى المشروع. احتفظ به على هاتفك فقط عند الحاجة لمراجعة القيم.

## القيم التي تُستخرج من ملف google-services.json

في GitHub repository افتح:
`Settings → Secrets and variables → Actions → New repository secret`

أنشئ الأسرار التالية، مع استخدام القيم المقابلة من ملف Firebase الذي نزّلته:

| اسم GitHub Secret | الحقل الذي تأخذ منه القيمة |
|---|---|
| `SAWT_FIREBASE_API_KEY` | `api_key[0].current_key` |
| `SAWT_FIREBASE_APP_ID` | `client[0].client_info.mobilesdk_app_id` |
| `SAWT_FIREBASE_SENDER_ID` | `project_info.project_number` |
| `SAWT_FIREBASE_PROJECT_ID` | `project_info.project_id` |
| `SAWT_GOOGLE_WEB_CLIENT_ID` | عنصر `oauth_client` الذي تكون قيمة `client_type` فيه `3`، أي Web client ID |
| `SAWT_API_BASE_URL` | رابط وظيفة SAWT في Supabase، وينتهي بـ `/functions/v1/sawt-api` |
| `SAWT_SUPABASE_PUBLISHABLE_KEY` | Publishable key من إعدادات مشروع Supabase |

لا تضع ملف Firebase Service Account JSON أو مفتاح LiveKit السري في GitHub أو داخل مشروع Flutter. هذه الأسرار تبقى في Supabase Edge Function Secrets فقط.

## بعد إضافة الأسرار

1. افتح تبويب `Actions` في مستودع GitHub.
2. اختر `SAWT Android APK`.
3. اضغط `Run workflow` وانتظر نتيجة البناء.
4. افتح سجل خطوة `Ensure a stable debug signing key`، وانسخ قيمة `SHA1` الظاهرة.
5. في Firebase Console افتح `Project settings → Your apps → Android app → Add fingerprint`، وأضف SHA-1.
6. بعد حفظ البصمة، أعد تشغيل Workflow لبناء APK جديد.

## بيانات تطبيق Firebase المسجل

- Firebase Project ID: `sawt-5b5e8`
- Android package name: `com.sawt.sawt`
- Firebase Android App ID: `1:836594297629:android:a7188d8080241f6e650ff4`
- Sender ID / Project number: `836594297629`

وجود هذه البيانات في الدليل لا يعني أن تسجيل Google أو الصوت قد اختُبر بالفعل. يجب إكمال GitHub Secrets، وإضافة SHA-1، ثم تثبيت APK واختبار تسجيل الدخول. وبعدها يُختبر LiveKit بشكل منفصل.
