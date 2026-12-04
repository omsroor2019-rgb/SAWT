# قائمة ربط SAWT من الهاتف

## قبل بناء APK

- [ ] Firebase project: `sawt-5b5e8`
- [ ] Android package: `com.sawt.sawt`
- [ ] Google sign-in مفعّل في Firebase
- [ ] Firestore `(default)` في `eur3` أُنشئت بوضع Production
- [ ] قواعد `firestore.rules` نُشرت في Firestore → Rules
- [ ] تم حفظ Supabase secrets: `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET`, `LIVEKIT_URL`, `FIREBASE_SERVICE_ACCOUNT_JSON`
- [ ] وظيفة `sawt-api` منشورة وVerify JWT متوقف
- [ ] GET على رابط الوظيفة يعرض `status: ok`
- [ ] GitHub repository يحتوي ملفات المجلد الداخلي `SAWT` في الجذر
- [ ] GitHub Actions secrets كاملة حسب README
- [ ] تم استخراج SHA-1 من أول بناء وإضافته إلى Android app في Firebase
- [ ] أُعيد بناء APK بعد إضافة SHA-1

## روابط مشروعك

- Firebase: https://console.firebase.google.com/
- Supabase: https://supabase.com/dashboard/project/pbqhnknxcpqsvuyyjnmi
- LiveKit: https://cloud.livekit.io/
- SAWT API: https://pbqhnknxcpqsvuyyjnmi.supabase.co/functions/v1/sawt-api

لا تُنشئ مستند `profiles/test-user` يدوياً. المستند الحقيقي ينشأ تلقائياً باستخدام Firebase UID عند أول تسجيل دخول من التطبيق.
