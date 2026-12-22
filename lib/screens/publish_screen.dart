import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/pro_export_service.dart';

class PublishScreen extends StatefulWidget {
  const PublishScreen({super.key});
  @override
  State<PublishScreen> createState() => _PublishScreenState();
}

class _PublishScreenState extends State<PublishScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _tags = TextEditingController();
  String? _video, _cover;
  String _privacy = 'خاص';
  String _platform = 'YouTube';
  bool _busy = false;
  bool _addBrand = false;
  static const _sites = {
    'YouTube': 'https://studio.youtube.com/',
    'Facebook': 'https://www.facebook.com/',
    'Instagram': 'https://www.instagram.com/',
    'TikTok': 'https://www.tiktok.com/upload',
    'Pinterest': 'https://www.pinterest.com/',
    'X': 'https://x.com/compose/post',
    'Vimeo': 'https://vimeo.com/upload',
    'Dailymotion': 'https://www.dailymotion.com/',
  };
  String get _caption => [_title.text.trim(), _description.text.trim(), _tags.text.trim()].where((s) => s.isNotEmpty).join('\n\n');
  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _tags.dispose();
    super.dispose();
  }
  void _notice(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
  Future<void> _pick(bool cover) async {
    try {
      final result = await FilePicker.platform.pickFiles(type: cover ? FileType.image : FileType.video);
      final path = result?.files.single.path;
      if (path == null || !mounted) return;
      setState(() { if (cover) { _cover = path; } else { _video = path; } });
    } catch (_) { _notice('تعذر اختيار الملف'); }
  }
  Future<void> _share() async {
    final path = _video;
    if (path == null || !await File(path).exists()) { _notice('اختر ملف فيديو صالحًا'); return; }
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final file = _addBrand ? await BrandedVideoPublication.prepare(File(path),requireVideoMark:true) : File(path);
      if (!mounted) return;
      await Share.shareXFiles([XFile(file.path)], text: _caption, subject: _title.text.trim());
    } catch (_) { _notice('تعذرت مشاركة الفيديو'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _open() async {
    try {
      await Clipboard.setData(ClipboardData(text: _caption));
      final opened = await launchUrl(Uri.parse(_sites[_platform]!), mode: LaunchMode.externalApplication);
      if (!opened) _notice('تعذر فتح المنصة');
    } catch (_) { _notice('تعذر فتح المنصة'); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('استوديو النشر')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('جهّز بيانات النشر ثم شارك الفيديو أو افتح المنصة. أكمل الرفع والخصوصية والصورة المصغرة داخل المنصة؛ لا يتم النشر تلقائيًا.'),
      const SizedBox(height: 12),
      OutlinedButton.icon(onPressed: _busy ? null : () => _pick(false), icon: const Icon(Icons.video_file), label: const Text('اختيار الفيديو')),
      if (_video != null) Text(_video!.split('/').last),
      SwitchListTile(value: _addBrand, onChanged: _busy ? null : (v) => setState(() => _addBrand = v),
        title: const Text('إضافة العلامة المائية WE CUT'), subtitle: const Text('فعّلها إذا لم يكن الفيديو يحمل العلامة بالفعل؛ قد يُحوّل الملف إلى MP4.')),
      TextField(controller: _title, maxLength: 100, decoration: const InputDecoration(labelText: 'عنوان الفيديو')),
      TextField(controller: _description, maxLines: 5, maxLength: 5000, decoration: const InputDecoration(labelText: 'الوصف والتوقيتات والروابط')),
      TextField(controller: _tags, decoration: const InputDecoration(labelText: 'الكلمات المفتاحية والهاشتاجات')),
      OutlinedButton.icon(onPressed: _busy ? null : () => _pick(true), icon: const Icon(Icons.image), label: const Text('اختيار الصورة المصغرة')),
      if (_cover != null) Image.file(File(_cover!), height: 120, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('تعذر عرض الصورة')),
      DropdownButton<String>(value: _privacy, isExpanded: true, items: ['خاص', 'عام', 'غير مدرج'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) { if (v != null) setState(() => _privacy = v); }),
      Text('الخصوصية المطلوبة: $_privacy — اضبطها يدويًا في المنصة'),
      DropdownButton<String>(value: _platform, isExpanded: true, items: _sites.keys.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: (v) { if (v != null) setState(() => _platform = v); }),
      FilledButton.icon(onPressed: _busy ? null : _share, icon: const Icon(Icons.share), label: const Text('مشاركة الفيديو إلى تطبيق النشر')),
      OutlinedButton.icon(onPressed: _busy ? null : _open, icon: const Icon(Icons.open_in_new), label: const Text('نسخ الوصف وفتح المنصة')),
      OutlinedButton(onPressed: () async { await Clipboard.setData(ClipboardData(text: _caption)); _notice('تم نسخ بيانات النشر'); }, child: const Text('نسخ العنوان والوصف والوسوم')),
    ]),
  );
}
