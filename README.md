# WE CUT — Islamic Video Studio

تطبيق Flutter للتصميم والمونتاج الإسلامي، مع فصل أدوات الفيديو والصوت ومساحة دمج مشتركة.

## المكونات
- `lib/models/project_model.dart`: نموذج بيانات المشروع والمسارات.
- `lib/managers/project_manager.dart`: إدارة المشروعات وحالتها.
- `lib/services/ffmpeg_service.dart`: معالجة الصوت والفيديو.
- `lib/services/media_import_service.dart`: استيراد الوسائط.
- `lib/services/project_storage_service.dart`: حفظ المشروعات وملفاتها.
- `lib/screens/`: الشاشة الرئيسية ولوحات الفيديو والصوت والدمج.

## متطلبات التشغيل
- Flutter SDK
- Android minSdk: 24 (بحسب إعداد FFmpeg المستخدم)

## التشغيل
```bash
flutter pub get
flutter run
```

## ملاحظة
هذا المستودع مخصص لمشروع WE CUT المستقل، ولا يرتبط بمستودع OpenCut الأصلي.
