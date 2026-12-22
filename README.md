# WE CUT — Islamic Video Studio

تطبيق Flutter للتصميم والمونتاج الإسلامي، مع فصل أدوات الفيديو والصوت ومساحة دمج مشتركة.

## المكونات
- `lib/models/project_model.dart`: نموذج بيانات المشروع والمسارات.
- `lib/managers/project_manager.dart`: إدارة المشروعات وحالتها.
- `lib/services/ffmpeg_service.dart`: معالجة الصوت والفيديو.
- `lib/services/media_import_service.dart`: استيراد الوسائط.
- `lib/services/project_storage_service.dart`: حفظ المشروعات وملفاتها.
- `lib/screens/`: الشاشة الرئيسية ولوحات الفيديو والصوت والدمج.

## متطلبات البناء
- Flutter 3.50.3 (إصدار CI المثبت).
- Dart 3.12 أو أحدث.
- Android minSdk: 24.
- يتطلب بناء Android وجود Android SDK وJava 17 ضمن بيئة Flutter.

## إعداد منصة Android لأول مرة
المستودع يحتوي حاليًا على كود Flutter، ويُنشأ هيكل Android بالأمر التالي من جذر المشروع:

```bash
flutter create --platforms=android --project-name we_cut --org com.wecut .
```

ثم اضبط `minSdk` في `android/app/build.gradle.kts` إلى 24، وبعدها:

```bash
flutter pub get
flutter analyze
flutter build apk --release --split-per-abi
```

ملف APK الناتج:
`build/app/outputs/flutter-apk/app-<abi>-release.apk` (حزمة مستقلة لكل معمارية)

يوجد سير عمل GitHub Actions ينشئ ملفات Android، ويحل الاعتماديات، ويجري التحليل والبناء، ولا يرفع APK عند الدفع الاعتيادي. الرفع محصور في تشغيل الإصدار النهائي المعتمد صراحةً بعد اجتياز بوابات التوقيع والتوافق ومراجعة التراخيص.

## محرك التصدير الهجين
مسار Android Media3 اختياري للتصدير المتوافق، مع رجوع آمن إلى FFmpeg لجميع الميزات الأخرى. راجع [مراجعة المحرك والحجم](docs/hybrid_export.md).

## ترخيص FFmpeg
الحزمة الحالية `ffmpeg_kit_flutter_new` هي نسخة Full GPL وتتضمن مكونات GPL مثل x264. يُحظر النشر النهائي حتى تُحسم طريقة توزيع التطبيق ومتطلبات GPL والحقوق الأخرى. راجع [سجل التدقيق](docs/dependency_license_review.md)؛ لا يُعد هذا تصريحًا بالنشر.

## ملاحظة
هذا المستودع مخصص لمشروع WE CUT المستقل، ولا يرتبط بمستودع OpenCut الأصلي.
