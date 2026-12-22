import 'dart:convert';
import 'dart:io';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'video_panel_screen.dart';
import 'link_download_screen.dart';
import 'publish_screen.dart';
import 'ai_assistant_screen.dart';
import 'audio_panel_screen.dart';
import 'shared_panel_screen.dart';
import 'transcript_panel_screen.dart';
import 'recovery_library_screen.dart';
import 'account_screen.dart';
import 'design_audio_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _blue = Color(0xFF347CA8);
  static const _deep = Color(0xFF24465D);
  bool _checking = false;
  static const _googlePlay = bool.fromEnvironment('WE_CUT_GOOGLE_PLAY');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkUpdates(context, silent: true);
    });
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _checkUpdates(BuildContext context, {bool silent = false}) async {
    if (_checking) return;
    // Play builds must hand off updates to the store; never suggest another APK.
    if (_googlePlay) {
      if (silent) return;
      _checking = true;
      try {
        final opened = await launchUrl(
          Uri.https('play.google.com', '/store/apps/details', {'id': 'com.wecut.we_cut'}),
          mode: LaunchMode.externalApplication,
        );
        if (!opened && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر فتح Google Play. حاول مرة أخرى.')));
        }
      } catch (_) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر فتح Google Play. حاول مرة أخرى.')));
      } finally {
        _checking = false;
      }
      return;
    }
    _checking = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final info = await PackageInfo.fromPlatform();
      final request = await client.getUrl(Uri.parse('https://api.github.com/repos/wesamhassa/-we-cut/releases/latest'));
      request.followRedirects=false;
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode == 404) {
        if (!silent && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد إصدار منشور متاح للتحديث حالياً')));
        return;
      }
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      final data = jsonDecode(await response.transform(utf8.decoder).join()) as Map<String, dynamic>;
      List<int> version(String v) => v.replaceFirst(RegExp(r'^v'), '').split('+').first.split('.').map(int.parse).toList();
      final current = version(info.version);
      final latest = version(data['tag_name'] as String);
      int compare = 0;
      for (var i = 0; i < 3; i++) {
        compare = (i < latest.length ? latest[i] : 0).compareTo(i < current.length ? current[i] : 0);
        if (compare != 0) break;
      }
      if (!context.mounted) return;
      if (compare <= 0) {
        if (!silent) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أنت تستخدم أحدث إصدار: ${info.version}')));
        return;
      }
      final uri = Uri.parse(data['html_url'] as String);
      if (uri.scheme != 'https' || uri.host != 'github.com' || !uri.path.startsWith('/wesamhassa/-we-cut/releases/')) throw const FormatException('Invalid release URL');
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('تحديث جديد متاح'),
        content: Text('الإصدار الحالي: ${info.version}\nالإصدار الجديد: ${data['tag_name']}\nحمّل APK من صفحة الإصدار وثبّته فوق النسخة الحالية إذا كان التوقيع مطابقاً.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لاحقاً')),
          TextButton(onPressed: () async { Navigator.pop(ctx); await launchUrl(uri, mode: LaunchMode.externalApplication); }, child: const Text('فتح صفحة التحديث')),
        ],
      ));
    } catch (e) {
      if (!silent&&context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر التحقق من التحديث. تحقق من الاتصال وحاول مجددًا.')));
    } finally { client.close(force: true); _checking = false; }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WE CUT', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'المزيد والإعدادات',
            icon: const Icon(Icons.more_vert),
            onPressed: () => _open(_MoreScreen(onCheckUpdates: (ctx) => _checkUpdates(ctx))),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('ابدأ التحرير', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: _deep)),
            const SizedBox(height: 4),
            const Text('حرّر الفيديو والصوت وأنشئ محتوى هادفًا.', style: TextStyle(color: _deep)),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => _open(const VideoPanelScreen()),
              icon: const Icon(Icons.add_circle_outline, size: 30),
              label: const Text('مشروع فيديو جديد', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              style: FilledButton.styleFrom(backgroundColor: _blue, minimumSize: const Size.fromHeight(76)),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: () => _open(const RecoveryLibraryScreen(standalone:true)),icon:const Icon(Icons.folder_open),label:const Text('مشروعاتي والاستعادة')),
            const SizedBox(height: 22),
            const Text('أدوات التحرير', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _deep)),
            const SizedBox(height: 8),
            _ToolTile(icon: Icons.design_services, title: 'استوديو التصميم والصوت', subtitle: 'تصميم الصور والنصوص ودمج الصوتيات', onTap: () => _open(const DesignAudioScreen())),
            _ToolTile(icon: Icons.movie_filter_rounded, title: 'قص الفيديو وتصديره', subtitle: 'القص والمقاسات والضغط واستخراج الصوت', onTap: () => _open(const VideoPanelScreen())),
            _ToolTile(icon: Icons.graphic_eq_rounded, title: 'تحرير الصوت', subtitle: 'التسجيل والقص والمؤثرات وتحويل الصيغ', onTap: () => _open(const AudioPanelScreen())),
            _ToolTile(icon: Icons.layers_rounded, title: 'دمج الفيديو والصوت', subtitle: 'تركيب المسارات والنصوص والآيات', onTap: () => _open(const SharedPanelScreen())),
            _ToolTile(icon: Icons.subtitles_rounded, title: 'محرر التفريغ العربي', subtitle: 'مراجعة النصوص والتوقيتات والترجمة', onTap: () => _open(const TranscriptPanelScreen())),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _open(_MoreScreen(onCheckUpdates: (ctx) => _checkUpdates(ctx))),
              icon: const Icon(Icons.apps_rounded),
              label: const Text('المزيد من الأدوات'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreScreen extends StatelessWidget {
  const _MoreScreen({required this.onCheckUpdates});
  final Future<void> Function(BuildContext) onCheckUpdates;

  @override
  Widget build(BuildContext context) {
    void open(Widget page) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('المزيد والإعدادات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ToolTile(icon: Icons.account_circle_outlined, title: 'حساب WE CUT', subtitle: 'تسجيل الدخول والمزامنة الاختيارية', onTap: () => open(const AccountScreen())),
          _ToolTile(icon: Icons.download_rounded, title: 'تحميل فيديو من رابط', subtitle: 'الروابط المسموح بتنزيلها والمشاركة', onTap: () => open(const LinkDownloadScreen())),
          _ToolTile(icon: Icons.share_rounded, title: 'استوديو النشر', subtitle: 'تجهيز بيانات النشر والمشاركة', onTap: () => open(const PublishScreen())),
          _ToolTile(icon: Icons.auto_awesome, title: 'WE CUT AI', subtitle: 'مساعد اختياري بمفتاح API خاص بك', onTap: () => open(const AiAssistantScreen())),
          const SizedBox(height: 12),
          _ToolTile(icon: Icons.system_update, title: 'التحقق من التحديث', subtitle: const bool.fromEnvironment('WE_CUT_GOOGLE_PLAY') ? 'التحقق عبر Google Play' : 'عرض الإصدار المنشور دون تنزيل تلقائي', onTap: () async { await onCheckUpdates(context); }),
          const SizedBox(height: 12),
          _ToolTile(icon: Icons.policy_outlined, title: 'تراخيص البرمجيات', subtitle: 'حقوق أصحاب المكتبات مفتوحة المصدر', onTap: () => showLicensePage(context: context, applicationName: 'WE CUT')),
          const Text('أدوات بلا موسيقى، مع التركيز على التلاوات والأصوات الطبيعية والخلفيات غير الحية.'),
        ],
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFE2F0FA),
          foregroundColor: const Color(0xFF285E83),
          child: Icon(icon),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_left),
        onTap: onTap,
      ),
    );
  }
}
