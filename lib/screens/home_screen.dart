import 'package:flutter/material.dart';
import 'video_panel_screen.dart';
import 'audio_panel_screen.dart';
import 'shared_panel_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static const Color _emerald = Color(0xFF075B50);
  static const Color _deepEmerald = Color(0xFF063F39);
  static const Color _gold = Color(0xFFC6A15B);
  static const Color _ivory = Color(0xFFF7F7F1);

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
                          Text('ISLAMIC VIDEO STUDIO', style: TextStyle(color: Color(0xFFC8D8D3), fontSize: 9, letterSpacing: 1.7, fontWeight: FontWeight.w600)),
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
                  style: TextStyle(color: Color(0xFFD3E3DE), fontSize: 13, height: 1.7),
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
        color: const Color(0xFFF0F3EB),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE1E8DA)),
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
                Text('أدوات بلا موسيقى، مع التركيز على التلاوات والأصوات الطبيعية والخلفيات غير الحية.', style: TextStyle(color: Color(0xFF65756E), fontSize: 11, height: 1.6)),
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

  static const Color emerald = Color(0xFF075B50);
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
            border: Border.all(color: const Color(0xFFE5E9E1)),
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
                  gradient: const LinearGradient(colors: [Color(0xFF0B7566), Color(0xFF06483F)]),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: Colors.white, size: 25),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Color(0xFF19332D), fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: const TextStyle(color: Color(0xFF708078), fontSize: 11, height: 1.5)),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: tags.map((tag) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(color: const Color(0xFFF0F4EF), borderRadius: BorderRadius.circular(20)),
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
