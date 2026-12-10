import 'dart:convert';
import 'dart:io';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'video_panel_screen.dart';
import 'design_audio_screen.dart';
import 'link_download_screen.dart';
import 'publish_screen.dart';
import 'ai_assistant_screen.dart';
import 'audio_panel_screen.dart';
import 'shared_panel_screen.dart';
import 'transcript_panel_screen.dart';
import 'account_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static const Color _emerald = Color(0xFF4A91C2);
  static const Color _deepEmerald = Color(0xFF285E83);
  static const Color _gold = Color(0xFFC6A15B);
  static const Color _ivory = Color(0xFFF5F9FC);

  Future<void> _checkUpdates(BuildContext context) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final info = await PackageInfo.fromPlatform();
      final request = await client.getUrl(Uri.parse('https://api.github.com/repos/wesamhassa/-we-cut/releases/latest'));
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode == 404) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد إصدار منشور متاح للتحديث حالياً')));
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أنت تستخدم أحدث إصدار: ${info.version}')));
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
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر التحقق من التحديث: $e')));
    } finally { client.close(force: true); }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _ivory,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _buildHero(context)),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'مساحة العمل',
                      style: TextStyle(
                        color: _deepEmerald,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'اختر اللوحة التي تريد العمل عليها',
                      style: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    _PanelCard(icon: Icons.design_services, title: 'استوديو التصميم والصوت', subtitle: 'صور متعددة وطبقات ونصوص ودمج الصوتيات', tags: const ['PNG', 'MP4', 'صوتيات متعددة'], destination: const DesignAudioScreen()),
                    const SizedBox(height: 12),
                    _PanelCard(
                      icon: Icons.movie_filter_rounded,
                      title: 'استوديو الفيديو',
                      subtitle: 'قص الفيديو وتحويله وضبط أبعاده لمنصات النشر',
                      tags: const ['قص وتقطيع', 'المقاسات', 'ضغط وتصدير'],
                      destination: const VideoPanelScreen(),
                    ),
                    const SizedBox(height: 12),
                    _PanelCard(
                      icon: Icons.graphic_eq_rounded,
                      title: 'استوديو الصوت',
                      subtitle: 'استيراد التلاوات والأصوات الطبيعية وقصها وتجهيزها',
                      tags: const ['MP3', 'تحرير الصوت', 'تحويل الصيغ'],
                      destination: const AudioPanelScreen(),
                    ),
                    const SizedBox(height: 12),
                    _PanelCard(
                      icon: Icons.layers_rounded,
                      title: 'الدمج والتصميم',
                      subtitle: 'تركيب النصوص والآيات ودمج مسارات الفيديو والصوت',
                      tags: const ['نصوص عربية', 'آيات قرآنية', 'دمج المسارات'],
                      destination: const SharedPanelScreen(),
                    ),
                    const SizedBox(height: 12),
                    _PanelCard(icon: Icons.download_rounded, title: 'تحميل فيديو من رابط', subtitle: 'تحميل ملف فيديو مباشر ومعاينته وتحريره', tags: const ['HTTPS', 'MP3', 'مشاركة'], destination: const LinkDownloadScreen()),
                    const SizedBox(height: 12),
                    _PanelCard(icon: Icons.subtitles_rounded, title: 'محرر التفريغ العربي', subtitle: 'استيراد النصوص والتوقيتات ومراجعتها ومشاركتها محلياً', tags: const ['TXT', 'SRT', 'VTT'], destination: const TranscriptPanelScreen()),
                    const SizedBox(height: 12),
                    _PanelCard(icon: Icons.publish, title: 'استوديو النشر', subtitle: 'تجهيز الفيديو والعنوان والوصف ومشاركته إلى منصات النشر', tags: const ['YouTube', 'الوصف', 'المشاركة'], destination: const PublishScreen()),
                    const SizedBox(height: 12),
                    _PanelCard(icon: Icons.auto_awesome, title: 'WE CUT AI', subtitle: 'مساعد ذكي بمفتاح API خاص بك', tags: const ['AI', 'API', 'الوصف'], destination: const AiAssistantScreen()),
                    const SizedBox(height: 12),
                    _PanelCard(icon: Icons.account_circle_outlined, title: 'حساب WE CUT', subtitle: 'التسجيل بالبريد الإلكتروني اختيارياً', tags: const ['Supabase', 'الحساب'], destination: const AccountScreen()),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(onPressed: () => _checkUpdates(context), icon: const Icon(Icons.system_update), label: const Text('التحقق من تحديث التطبيق')),
                    const SizedBox(height: 22),
                    _buildPrinciplesCard(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHero(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [_emerald, _deepEmerald],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(30)),
      ),
      child: Stack(
        children: [
          Positioned(
            left: -34,
            top: -42,
            child: Icon(Icons.auto_awesome, size: 190, color: Colors.white.withValues(alpha: 0.035)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 30),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                      ),
                      child: const Icon(Icons.cut_rounded, color: _gold, size: 24),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('WE CUT', style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: 2.2)),
                          SizedBox(height: 2),
                          Text('ISLAMIC VIDEO STUDIO', style: TextStyle(color: Color(0xFFD5E8F4), fontSize: 9, letterSpacing: 1.7, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.check_circle, size: 13, color: _gold),
                          SizedBox(width: 6),
                          Text('جاهز للعمل', style: TextStyle(color: Colors.white, fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                const Text(
                  'اصنع محتوى هادفًا\nبأدوات احترافية',
                  style: TextStyle(color: Colors.white, fontSize: 27, height: 1.35, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 9),
                const Text(
                  'مساحة موحدة لتحرير الفيديو والصوت وتصميم النصوص والآيات.',
                  style: TextStyle(color: Color(0xFFD5E8F4), fontSize: 13, height: 1.7),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    _heroMetric(Icons.movie_outlined, 'فيديو'),
                    const SizedBox(width: 18),
                    _heroMetric(Icons.graphic_eq_rounded, 'صوت'),
                    const SizedBox(width: 18),
                    _heroMetric(Icons.layers_outlined, 'تصميم'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroMetric(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: _gold),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildPrinciplesCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FA),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFDCEAF3)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: _gold.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.spa_outlined, color: _deepEmerald),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('هوية هادئة ومحتوى هادف', style: TextStyle(color: _deepEmerald, fontWeight: FontWeight.w800)),
                SizedBox(height: 3),
                Text('أدوات بلا موسيقى، مع التركيز على التلاوات والأصوات الطبيعية والخلفيات غير الحية.', style: TextStyle(color: Color(0xFF718796), fontSize: 11, height: 1.6)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tags,
    required this.destination,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<String> tags;
  final Widget destination;

  static const Color emerald = Color(0xFF4A91C2);
  static const Color gold = Color(0xFFC6A15B);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => destination)),
        child: Container(
          padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFDCE8F0)),
            boxShadow: const [
              BoxShadow(color: Color(0x0D173B33), blurRadius: 18, offset: Offset(0, 7)),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF5AA6D1), Color(0xFF347CA8)]),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: Colors.white, size: 25),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Color(0xFF24465D), fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: const TextStyle(color: Color(0xFF718796), fontSize: 11, height: 1.5)),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: tags.map((tag) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFFEDF5FA), borderRadius: BorderRadius.circular(20)),
                        child: Text(tag, style: const TextStyle(color: emerald, fontSize: 9, fontWeight: FontWeight.w600)),
                      )).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.arrow_back_ios_new_rounded, color: gold, size: 15),
            ],
          ),
        ),
      ),
    );
  }
}
