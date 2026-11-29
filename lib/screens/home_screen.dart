import 'package:flutter/material.dart';
import 'video_panel_screen.dart';
import 'audio_panel_screen.dart';
import 'shared_panel_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF1B5E20),
              Color(0xFF004D40),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 36),
              const Text(
                'WE CUT',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 42,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 4,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'للتصميم والمونتاج الإسلامي',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 36),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  children: [
                    _buildPanelCard(
                      context: context,
                      icon: Icons.audiotrack_rounded,
                      title: 'لوحة الصوت وملفات MP3',
                      subtitle: 'استيراد وقص ودمج وتحويل ملفات MP3 والتلاوات',
                      accentColor: const Color(0xFF6A1B9A),
                      destination: const AudioPanelScreen(),
                    ),
                    const SizedBox(height: 16),
                    _buildPanelCard(
                      context: context,
                      icon: Icons.movie_creation_rounded,
                      title: 'لوحة الفيديو',
                      subtitle: 'قص، ضغط، وتحويل صيغ الفيديو بدقة عالية',
                      accentColor: const Color(0xFF2E7D32),
                      destination: const VideoPanelScreen(),
                    ),
                    const SizedBox(height: 16),
                    _buildPanelCard(
                      context: context,
                      icon: Icons.layers_rounded,
                      title: 'لوحة الدمج والتصميم',
                      subtitle: 'دمج المقاطع وتركيب التلاوات والآيات القرآنية',
                      accentColor: const Color(0xFF00695C),
                      destination: const SharedPanelScreen(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPanelCard({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accentColor,
    required Widget destination,
  }) {
    return Material(
      color: const Color(0xF5FFFFFF),
      borderRadius: BorderRadius.circular(18),
      elevation: 3,
      shadowColor: Colors.black26,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => destination),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: accentColor,
                child: Icon(icon, color: Colors.white, size: 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1A1A1A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.grey[700],
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 18,
                color: Colors.grey[600],
              ),
            ],
          ),
        ),
      ),
    );
  }
}