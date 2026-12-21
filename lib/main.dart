import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'screens/home_screen.dart';
import 'screens/audio_panel_screen.dart';
import 'screens/video_panel_screen.dart';
import 'services/native_notice_evidence.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  LicenseRegistry.addLicense(() async* {
    for (final entry in const {'Cairo':'assets/fonts/OFL-Cairo.txt','Amiri':'assets/fonts/OFL-Amiri.txt'}.entries) {
      yield LicenseEntryWithLineBreaks([entry.key], await rootBundle.loadString(entry.value));
    }
  });

  LicenseRegistry.addLicense(NativeNoticeEvidence.licenseEntries);

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const WeCutApp());
}

class WeCutApp extends StatefulWidget {
  const WeCutApp({super.key,this.home});
  final Widget? home;

  @override
  State<WeCutApp> createState() => _WeCutAppState();
}

class _WeCutAppState extends State<WeCutApp> {
  final _navigator = GlobalKey<NavigatorState>();
  static const _share = MethodChannel('com.wecut/share');
  bool _receiving = false;
  @override
  void initState() {
    super.initState();
    _share.setMethodCallHandler((call) async {
      if (call.method == 'available') await _receive();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _receive());
  }

  Future<void> _receive() async {
    if (_receiving) return;
    _receiving = true;
    try {
      final media = await _share.invokeMapMethod<String, dynamic>('receive');
      if (!mounted || media == null) return;
      final path = media['path'] as String;
      _navigator.currentState?.push(MaterialPageRoute<void>(
        builder: (_) => media['video'] == true ? VideoPanelScreen(sharedPath: path) : AudioPanelScreen(sharedPath: path),
      ));
    } on MissingPluginException {
      // Sharing is Android-only.
    } catch (e) {
      final ctx = _navigator.currentContext;
      if (mounted && ctx != null) {
        showDialog<void>(context: ctx, builder: (_) => AlertDialog(title: const Text('تعذر استيراد الملف'), content: Text('$e')));
      }
    } finally {
      _receiving = false;
    }
  }

  @override
  void dispose() {
    _share.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const primarySeedColor = Color(0xFF4A91C2);

    return MaterialApp(
      title: 'WE CUT',
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: primarySeedColor,
          brightness: Brightness.light,
        ),
        fontFamily: 'Cairo',
        scaffoldBackgroundColor: const Color(0xFFF5F9FC),
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          elevation: 0,
          backgroundColor: Color(0xFF4A91C2),
          foregroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
        ),
        dividerColor: const Color(0xFFDCE8F0),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFFBFDFF),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFD5E5EF)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFD5E5EF)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF4A91C2), width: 1.5),
          ),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: const Color(0xFFFFFFFF),
          margin: const EdgeInsets.only(bottom: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFDCE8F0)),
          ),
        ),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: widget.home ?? const HomeScreen(),
    );
  }
}
