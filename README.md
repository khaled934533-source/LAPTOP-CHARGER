# شحن اللابتوب | Laptop Charger

تطبيق Flutter لمراقبة بطارية جهاز Windows وعرض حالتها وسجلها على Android عبر خادم HTTPS.

## الحالة الحالية
هذه هي النسخة التأسيسية (MVP): واجهة Android/Windows، قراءة البطارية عبر `battery_plus`، سجل محلي، وإرسال/قراءة الحالة من API. يلزم نشر الخادم على HTTPS وربط عنوانه ورمز الجهاز في التطبيق.

**تنبيهات مهمة:** إرسال إشعارات موثوقة عندما يكون تطبيق Android مغلقاً يتطلب إعداد Firebase Cloud Messaging (FCM) وخادم إرسال موثوق. هذه النسخة لا تدّعي أن FCM مهيأ تلقائياً. كذلك يجب أن يبقى برنامج Windows عاملاً ومتصلًا بالإنترنت حتى يرفع القياسات.

## المتطلبات
- Flutter stable (Dart 3)
- Android SDK
- Windows 10/11 مع Visual Studio Desktop development with C++
- Python 3.11+ للخادم

## تشغيل Flutter
```bash
flutter pub get
flutter run -d windows
# أو
flutter run -d android
```

من الإعدادات داخل التطبيق أدخل عنوان API المنشور (مثال: `https://your-domain.example`) ورمز الجهاز نفسه على الجهازين.

## تشغيل الخادم محلياً
```bash
cd server
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
set LAPTOP_API_TOKEN=change-this-to-a-long-random-secret
uvicorn app:app --host 0.0.0.0 --port 8000
```
استخدم متغير البيئة `LAPTOP_API_TOKEN` نفسه في التطبيق. لا تفتح منفذ الخادم مباشرة للإنترنت؛ انشره خلف HTTPS.

## GitHub Actions
Workflow Android APK وWindows build يعمل عند push أو يدوياً. نواتج البناء تظهر في Actions artifacts.

## مخطط الإصدارات التالية
1. FCM مع Firebase project وservice-account secret (لا تضع مفاتيح Firebase الخاصة في Git).
2. تشغيل مراقبة Windows عند تسجيل الدخول وتقليلها إلى system tray.
3. مصادقة/إدارة أجهزة متعددة وتحسين مزامنة السجل.
