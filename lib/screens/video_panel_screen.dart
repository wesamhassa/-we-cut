import 'time_range_dialog.dart';
import 'effects_studio_screen.dart';
import 'layer_studio_screen.dart';
import 'smart_studio_screen.dart';
import 'recovery_library_screen.dart';
import 'timeline_studio_screen.dart';
import 'professional_export_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../services/ffmpeg_service.dart';
import '../services/pro_export_service.dart';
import '../services/media_import_service.dart';
import '../services/export_destination_service.dart';
import '../services/transcript_library.dart';

class VideoPanelScreen extends StatefulWidget {
  const VideoPanelScreen({super.key, this.sharedPath, this.initialSubtitlePath});
  final String? initialSubtitlePath;
  final String? sharedPath;

  @override
  State<VideoPanelScreen> createState() => _VideoPanelScreenState();
}

class _VideoPanelScreenState extends State<VideoPanelScreen> {
  VideoPlayerController? _controller;

  File? _importedVideoFile;
  File? _processedOutputFile;
  File? _publishedOutputFile;

  String _originalFileName = '';
  String _statusMessage = '';

  bool _isImporting = false;
  bool _isProcessing = false;
  bool _isPlaying = false;
  bool _isError = false;

  Duration _totalDuration = Duration.zero;
  Duration _currentPosition = Duration.zero;

  RangeValues _trimRange = const RangeValues(0, 1000);
  int _selectedCrf = 28;
  bool _improveSpeech = false;
  String _targetFormat = 'mp4';
  String _platformPreset = 'reels';
  bool _cropToFill = true;
  String _background = 'black';
  String? _subtitlePath;
  String _subtitleFont = 'Noto Naskh Arabic';
  String _subtitleColor = 'white';
  int _subtitlePosition = 2;
  double _subtitleSize = 24;

  static const Map<String, Map<String, Object>> _platformPresets = {
    'reels': {'label': 'Full HD رأسي — Reels / TikTok / Shorts', 'width': 1080, 'height': 1920},
    'story': {'label': 'Full HD رأسي — Stories', 'width': 1080, 'height': 1920},
    'feed': {'label': 'Full HD — منشور عمودي', 'width': 1080, 'height': 1350},
    'square': {'label': 'Full HD — منشور مربع', 'width': 1080, 'height': 1080},
    'youtube': {'label': 'Full HD أفقي — YouTube', 'width': 1920, 'height': 1080},
    'classic': {'label': '4:3 تقليدي', 'width': 1440, 'height': 1080},
    'cinema': {'label': '21:9 سينمائي', 'width': 1680, 'height': 720},
    'facebook': {'label': 'HD أفقي — Facebook', 'width': 1280, 'height': 720},
  };

  static const Color accentColor = Color(0xFF4A91C2);
  static const Color darkGreen = Color(0xFF285E83);

  @override
  void initState() {
    super.initState();
    _subtitlePath = widget.initialSubtitlePath;
    if (widget.sharedPath != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _importVideo(sharedPath: widget.sharedPath); });
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  void _disposeController() {
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onVideoTick);
      old.dispose();
    }
  }

  void _onVideoTick() {
    final ctrl = _controller;
    if (!mounted || ctrl == null || !ctrl.value.isInitialized) return;

    final pos = ctrl.value.position;
    final dur = ctrl.value.duration;
    final playing = ctrl.value.isPlaying;

    if (dur > Duration.zero && pos >= dur && playing) {
      ctrl.pause();
      ctrl.seekTo(Duration.zero);
    }

    setState(() {
      _currentPosition = pos;
      _isPlaying = ctrl.value.isPlaying;
    });
  }

  Future<Directory> _getWorkspace(String folder) async {
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(docs.path, 'WE_CUT', folder));

    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<void> _importVideo({bool allowAnyFallback = false, String? sharedPath}) async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final result = sharedPath == null ? await FilePicker.platform.pickFiles(
        type: allowAnyFallback ? FileType.any : FileType.video,
        allowMultiple: false,
        withData: false,
      ) : null;

      if (sharedPath == null && (result == null || result.files.isEmpty)) return;

      final picked = sharedPath == null ? result!.files.single : PlatformFile(name: p.basename(sharedPath), size: await File(sharedPath).length(), path: sharedPath);
      final destination = await MediaImportService.importPickedFile(
        pickedFile: picked,
        subFolder: 'video',
        prefix: 'video',
        fallbackExtension: '.mp4',
      );

      await _loadVideoIntoPlayer(destination);

      if (!mounted) return;
      setState(() {
        _importedVideoFile = destination;
        _processedOutputFile = null;
        _publishedOutputFile = null;
        if (_subtitlePath == null) _subtitlePath = widget.initialSubtitlePath;
        _originalFileName = picked.name;
        _statusMessage = 'تم استيراد الفيديو وتجهيزه للتحرير بنجاح.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر استيراد ملف الفيديو:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  Future<void> _loadVideoIntoPlayer(File videoFile) async {
    _disposeController();

    final controller = VideoPlayerController.file(videoFile);
    await controller.initialize();
    controller.addListener(_onVideoTick);

    final duration = controller.value.duration;
    final totalMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1000.0;

    if (!mounted) {
      controller.removeListener(_onVideoTick);
      await controller.dispose();
      return;
    }

    setState(() {
      _controller = controller;
      _totalDuration = duration;
      _currentPosition = Duration.zero;
      _isPlaying = false;
      _trimRange = RangeValues(0, totalMs);
    });
  }

  Future<void> _openFullscreenPreview() async {
    final file = _importedVideoFile;
    final ctrl = _controller;
    if (file == null || ctrl == null || _isProcessing) return;
    final wasPlaying = ctrl.value.isPlaying;
    final position = ctrl.value.position;
    await ctrl.pause();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenVideoPreview(
          videoFile: file,
          initialPosition: position,
        ),
      ),
    );
    if (!mounted || _controller != ctrl) return;
    if (wasPlaying) await ctrl.play();
  }

  Future<void> _togglePlayPause() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _isProcessing) return;

    try {
      if (ctrl.value.isPlaying) {
        await ctrl.pause();
      } else {
        if (ctrl.value.position >= ctrl.value.duration) {
          await ctrl.seekTo(Duration.zero);
        }
        await ctrl.play();
      }
    } catch (e) {
      _showError('تعذر تشغيل الفيديو: $e');
    }
  }

  Future<void> _seekTo(double milliseconds) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    await ctrl.seekTo(Duration(milliseconds: milliseconds.toInt()));
  }

  Future<void> _previewTrimmedSection() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _isProcessing) return;

    try {
      await ctrl.pause();
      await ctrl.seekTo(Duration(milliseconds: _trimRange.start.toInt()));
      await ctrl.play();
    } catch (e) {
      _showError('تعذرت معاينة الجزء المحدد: $e');
    }
  }

  void _adjustTrimStart(int deltaMs) {
    final maxMs = _totalDuration.inMilliseconds.toDouble();
    if (maxMs < 500) return;

    final newStart =
        (_trimRange.start + deltaMs).clamp(0.0, _trimRange.end - 300).toDouble();
    setState(() {
      _trimRange = RangeValues(newStart, _trimRange.end);
    });
  }

  void _adjustTrimEnd(int deltaMs) {
    final maxMs = _totalDuration.inMilliseconds.toDouble();
    if (maxMs < 500) return;

    final newEnd =
        (_trimRange.end + deltaMs).clamp(_trimRange.start + 300, maxMs).toDouble();
    setState(() {
      _trimRange = RangeValues(_trimRange.start, newEnd);
    });
  }

  Future<void> _runVideoOperation(
    Future<File> Function() operation,
    String actionLabel, {
    bool reloadVideoPlayer = true,
  }) async {
    final input = _importedVideoFile;
    if (input == null || _isProcessing) return;

    setState(() {
      _isProcessing = true;
      _statusMessage = 'جاري $actionLabel... يرجى الانتظار';
      _isError = false;
    });

    try {
      if (!await ExportDestinationService.ensureConfigured(context)) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار وجهة الحفظ.');
        return;
      }
      await _controller?.pause();

      final result = await operation();
      if (!await result.exists() || await result.length() == 0) {
        throw Exception('لم ينتج محرك المعالجة ملفاً صالحاً.');
      }

      if(mounted)setState(()=>_statusMessage='جاري تجهيز النسخة النهائية بعلامة WE CUT…');
      final published = await BrandedVideoPublication.prepare(result);
      if (!mounted) return;
      final savedLocation = await ExportDestinationService.save(context, published);
      if (savedLocation == null) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار الملف في منتقي النظام.');
        return;
      }
      final savedFile = result;

      if (reloadVideoPlayer) {
        await _loadVideoIntoPlayer(savedFile);
        _importedVideoFile = savedFile;
        _originalFileName = p.basename(savedFile.path);
      }

      if (!mounted) return;
      setState(() {
        _processedOutputFile = savedFile;
        _publishedOutputFile = published;
        _statusMessage =
            'تم $actionLabel بنجاح.\nمكان الحفظ:\n$savedLocation';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'حدث خطأ أثناء $actionLabel:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    final tenths = duration.inMilliseconds.remainder(1000) ~/ 100;

    final time = [
      if (hours > 0) hours.toString().padLeft(2, '0'),
      minutes.toString().padLeft(2, '0'),
      seconds.toString().padLeft(2, '0'),
    ].join(':');

    return '$time.$tenths';
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red.shade800,
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFDCE8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: accentColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildImportPanel() {
    return _sectionCard(
      title: 'استيراد ملفات الفيديو',
      icon: Icons.video_library_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            onPressed: (_isImporting || _isProcessing)
                ? null
                : () => _importVideo(),
            icon: _isImporting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.movie_creation_rounded),
            label: const Text('استيراد فيديو من الجهاز'),
            style: ElevatedButton.styleFrom(
              backgroundColor: darkGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
          TextButton.icon(
            onPressed: (_isImporting || _isProcessing)
                ? null
                : () => _importVideo(allowAnyFallback: true),
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('فتح جميع أنواع الملفات'),
          ),
          const Text(
            'الصيغ المدعومة: MP4، MOV، MKV، AVI، WEBM',
            style: TextStyle(fontSize: 11, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildVideoPreviewPanel() {
    final ctrl = _controller;
    if (_importedVideoFile == null ||
        ctrl == null ||
        !ctrl.value.isInitialized) {
      return const SizedBox.shrink();
    }

    final maxMs = _totalDuration.inMilliseconds > 0
        ? _totalDuration.inMilliseconds.toDouble()
        : 1000.0;
    final currentMs =
        _currentPosition.inMilliseconds.toDouble().clamp(0.0, maxMs).toDouble();

    return _sectionCard(
      title: 'مشغل الفيديو والمعاينة',
      icon: Icons.smart_display_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              color: Colors.black,
              constraints: const BoxConstraints(maxHeight: 260),
              child: AspectRatio(
                aspectRatio: ctrl.value.aspectRatio > 0
                    ? ctrl.value.aspectRatio
                    : 16 / 9,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.contain,
                      child: SizedBox(
                        width: ctrl.value.size.width,
                        height: ctrl.value.size.height,
                        child: VideoPlayer(ctrl),
                      ),
                    ),
                    GestureDetector(
                      onTap: _togglePlayPause,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                          color: Colors.black45,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 38,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _openFullscreenPreview,
              icon: const Icon(Icons.fullscreen_rounded),
              label: const Text('معاينة ملء الشاشة'),
            ),
          ),
          Text(
            'دقة المصدر: ${ctrl.value.size.width.round()} × ${ctrl.value.size.height.round()} بكسل',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
          const SizedBox(height: 10),
          Text(
            _originalFileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          Slider(
            value: currentMs,
            min: 0,
            max: maxMs,
            activeColor: accentColor,
            onChanged: _isProcessing ? null : _seekTo,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(_currentPosition),
                style: const TextStyle(fontSize: 12),
              ),
              Text(
                _formatDuration(_totalDuration),
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOriginalQualityPanel() {
    final ctrl = _controller;
    if (_importedVideoFile == null || ctrl == null || !ctrl.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final size = ctrl.value.size;
    final lowResolution = size.shortestSide < 720;
    return _sectionCard(
      title: 'جودة المحتوى الأصلي قبل النشر',
      icon: Icons.fact_check_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('دقة الملف الحالي: ${size.width.round()} × ${size.height.round()}'),
          Text(lowResolution
              ? 'تنبيه: دقة المصدر منخفضة. يفضل الرجوع إلى التسجيل الأصلي؛ تكبير الصورة لا يستعيد التفاصيل المفقودة.'
              : 'دقة المصدر مناسبة مبدئياً. افحص وضوح الصورة والصوت بالمعاينة.'),
          const SizedBox(height: 8),
          const Text('راجع ملكية الصوت والصورة، وأضف شرحك أو تسجيلك الأصلي عند الحاجة. افحص النصوص والعلامات المائية ورموز QR يدوياً. لا يضمن هذا الفحص أهلية الترشيح.'),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('تحسين وضوح التسجيل البشري'),
            subtitle: const Text('تقليل ضوضاء خفيف وضبط مستوى الصوت؛ أوقفه إذا تغير طابع التلاوة.'),
            value: _improveSpeech,
            onChanged: _isProcessing || _isImporting ? null : (value) => setState(() => _improveSpeech = value),
          ),
          FilledButton.icon(
            onPressed: _isProcessing || _isImporting ? null : () {
              final input = _importedVideoFile;
              if (input == null) return;
              _runVideoOperation(
                () => FFmpegService.resizeVideoForPlatform(
                  input: input.path,
                  width: 1080,
                  height: 1920,
                  cropToFill: false,
                  background: 'black',
                  crf: 18,
                  improveSpeech: _improveSpeech,
                ),
                'تصدير نسخة رأسية عالية الجودة',
                reloadVideoPlayer: false,
              );
            },
            icon: const Icon(Icons.high_quality),
            label: const Text('تصدير 1080p مع الحفاظ على كامل الصورة'),
          ),
          const Text('MP4 / H.264 / 30 fps / AAC 192 kbps. يحفظ نسخة جديدة ولا يقتطع الصورة.'),
        ],
      ),
    );
  }

  Widget _buildTrimPanel() {
    if (_importedVideoFile == null) return const SizedBox.shrink();

    final maxMs = _totalDuration.inMilliseconds > 0
        ? _totalDuration.inMilliseconds.toDouble()
        : 1000.0;

    return _sectionCard(
      title: 'قص وتحديد مشاهد الفيديو',
      icon: Icons.content_cut_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'البداية: ${_formatDuration(Duration(milliseconds: _trimRange.start.toInt()))}',
                style: const TextStyle(fontSize: 12),
              ),
              Text(
                'النهاية: ${_formatDuration(Duration(milliseconds: _trimRange.end.toInt()))}',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
          OutlinedButton.icon(onPressed: _isProcessing || _totalDuration == Duration.zero ? null : () async { final range = await editTimeRange(context, _trimRange, _totalDuration.inMilliseconds.toDouble()); if (mounted && range != null) setState(() => _trimRange = range); }, icon: const Icon(Icons.edit), label: const Text('كتابة البداية والنهاية بالدقائق والثواني')),
          RangeSlider(
            values: RangeValues(
              _trimRange.start.clamp(0.0, maxMs).toDouble(),
              _trimRange.end.clamp(0.0, maxMs).toDouble(),
            ),
            min: 0,
            max: maxMs,
            activeColor: accentColor,
            onChanged: _isProcessing
                ? null
                : (values) {
                    if (values.end - values.start >= 300) {
                      setState(() => _trimRange = values);
                    }
                  },
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              OutlinedButton(
                onPressed: _isProcessing ? null : () => _adjustTrimStart(-500),
                child: const Text('البداية -0.5ث'),
              ),
              OutlinedButton(
                onPressed: _isProcessing ? null : () => _adjustTrimStart(500),
                child: const Text('البداية +0.5ث'),
              ),
              OutlinedButton(
                onPressed: _isProcessing ? null : () => _adjustTrimEnd(-500),
                child: const Text('النهاية -0.5ث'),
              ),
              OutlinedButton(
                onPressed: _isProcessing ? null : () => _adjustTrimEnd(500),
                child: const Text('النهاية +0.5ث'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isProcessing ? null : _previewTrimmedSection,
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  label: const Text('معاينة'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _isProcessing
                      ? null
                      : () {
                          _runVideoOperation(
                            () => FFmpegService.trimVideo(
                              input: _importedVideoFile!.path,
                              start: Duration(
                                milliseconds: _trimRange.start.toInt(),
                              ),
                              end: Duration(
                                milliseconds: _trimRange.end.toInt(),
                              ),
                            ),
                            'قص الفيديو',
                          );
                        },
                  icon: const Icon(Icons.cut_rounded),
                  label: const Text('تنفيذ القص'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4A91C2),
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openEffectsStudio() async {
    final source = _importedVideoFile;
    if (source == null || _isProcessing || _isImporting) return;
    await _controller?.pause();
    if (!mounted) return;
    final result = await Navigator.push<File>(context, MaterialPageRoute(builder: (_) =>
      EffectsStudioScreen(source: source, selection: _trimRange)));
    if (!mounted || result == null) return;
    await _runVideoOperation(() async => result, 'تطبيق مكتبة المؤثرات');
  }

  Future<void> _openTimelineStudio() async {
    final source = _importedVideoFile;
    if (source == null || _isProcessing || _isImporting) return;
    await _controller?.pause();
    if (!mounted) return;
    final result = await Navigator.push<File>(context, MaterialPageRoute(builder: (_) =>
      TimelineStudioScreen(source: source)));
    if (!mounted || result == null) return;
    await _runVideoOperation(() async => result, 'المونتاج متعدد المسارات');
  }

  Future<void> _openLayerStudio() async {
    final source = _importedVideoFile;
    if (source == null || _isProcessing || _isImporting) return;
    await _controller?.pause();
    if (!mounted) return;
    final result = await Navigator.push<File>(context, MaterialPageRoute(builder: (_) =>
      LayerStudioScreen(source: source)));
    if (!mounted || result == null) return;
    await _runVideoOperation(() async => result, 'تركيب الطبقات');
  }

  Future<void> _openSmartStudio() async {
    final source = _importedVideoFile;
    if (source == null || _isProcessing || _isImporting) return;
    await _controller?.pause();
    if (!mounted) return;
    final result = await Navigator.push<File>(context, MaterialPageRoute(builder: (_) =>
      SmartStudioScreen(source: source)));
    if (!mounted || result == null) return;
    await _runVideoOperation(() async => result, 'المونتاج الذكي');
  }

  Future<void> _openRecoveryLibrary() async {
    if(_isProcessing||_isImporting)return;
    await _controller?.pause();
    if(!mounted)return;
    final result=await Navigator.push<File>(context,MaterialPageRoute(builder:(_)=>const RecoveryLibraryScreen()));
    if(!mounted||result==null)return;
    try{
      await _loadVideoIntoPlayer(result);
      if(!mounted)return;
      setState((){
        _importedVideoFile=result;_processedOutputFile=result;_publishedOutputFile=null;_originalFileName=p.basename(result.path);
        _statusMessage='النسخة المستعادة في مساحة التطبيق.';
      });
      await _runVideoOperation(() async=>result,'حفظ نتيجة المشروع المستعاد',reloadVideoPlayer:false);
    }catch(e){_showError('تعذر فتح نتيجة الاستعادة: $e');}
  }

  Future<void> _openProfessionalExport() async {
    final source = _importedVideoFile;
    if (source == null || _isProcessing || _isImporting) return;
    await _controller?.pause();
    if (!mounted) return;
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
      ProfessionalExportScreen(source: source, video: true,
        selectionStartMs: _trimRange.start.round(), selectionEndMs: _trimRange.end.round())));
  }

  Widget _buildPlatformExportPanel() {
    if (_importedVideoFile == null) return const SizedBox.shrink();

    final preset = _platformPresets[_platformPreset]!;
    final width = preset['width'] as int;
    final height = preset['height'] as int;

    return _sectionCard(
      title: 'مقاسات التصدير حسب منصة العرض',
      icon: Icons.aspect_ratio_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            value: _platformPreset,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'اختر منصة العرض',
              border: OutlineInputBorder(),
            ),
            items: _platformPresets.entries.map((entry) {
              final w = entry.value['width'];
              final h = entry.value['height'];
              return DropdownMenuItem(
                value: entry.key,
                child: Text(
                  '${entry.value['label']}  •  $w × $h',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: _isProcessing
                ? null
                : (value) {
                    if (value != null) setState(() => _platformPreset = value);
                  },
          ),
          const SizedBox(height: 12),
          const Text(
            'طريقة ملاءمة الفيديو داخل المقاس الجديد',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          RadioListTile<bool>(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: true,
            groupValue: _cropToFill,
            onChanged: _isProcessing
                ? null
                : (value) {
                    if (value != null) setState(() => _cropToFill = value);
                  },
            title: const Text('ملء الإطار (قص الزوائد)'),
            subtitle: const Text('يملأ الشاشة وقد يقتطع أجزاء من الأطراف'),
          ),
          RadioListTile<bool>(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: false,
            groupValue: _cropToFill,
            onChanged: _isProcessing
                ? null
                : (value) {
                    if (value != null) setState(() => _cropToFill = value);
                  },
            title: const Text('احتواء كامل (إظهار الفيديو كله)'),
            subtitle: const Text('يحافظ على كامل الصورة مع حواف عند الحاجة'),
          ),
          if (!_cropToFill) DropdownButtonFormField<String>(
            value: _background,
            decoration: const InputDecoration(labelText: 'خلفية الفيديو'),
            items: const [
              DropdownMenuItem(value: 'black', child: Text('أسود')),
              DropdownMenuItem(value: 'white', child: Text('أبيض')),
              DropdownMenuItem(value: 'blue', child: Text('أزرق')),
              DropdownMenuItem(value: 'blur', child: Text('خلفية ضبابية')),
            ],
            onChanged: _isProcessing ? null : (v) { if (v != null) setState(() => _background = v); },
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              'المقاس الناتج: $width × $height بكسل  •  MP4 / H.264',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _isProcessing
                ? null
                : () {
                    _runVideoOperation(
                      () => FFmpegService.resizeVideoForPlatform(
                        input: _importedVideoFile!.path,
                        width: width,
                        height: height,
                        cropToFill: _cropToFill,
                        background: _background,
                        crf: _selectedCrf,
                      ),
                      'تجهيز الفيديو لمقاس المنصة',
                    );
                  },
            icon: const Icon(Icons.ios_share_rounded),
            label: const Text('تصدير بالمقاس المختار'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompressPanel() {
    if (_importedVideoFile == null) return const SizedBox.shrink();

    return _sectionCard(
      title: 'ضغط وتقليل حجم الفيديو',
      icon: Icons.compress_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int>(
            value: _selectedCrf,
            decoration: const InputDecoration(
              labelText: 'مستوى الجودة والضغط',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: 22,
                child: Text('جودة عالية (حجم متوسط)'),
              ),
              DropdownMenuItem(
                value: 28,
                child: Text('جودة متوازنة (موصى به)'),
              ),
              DropdownMenuItem(
                value: 34,
                child: Text('ضغط قوي (مناسب للواتساب وتليجرام)'),
              ),
            ],
            onChanged: _isProcessing
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _selectedCrf = value);
                    }
                  },
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _isProcessing
                ? null
                : () {
                    _runVideoOperation(
                      () => FFmpegService.compressVideo(
                        input: _importedVideoFile!.path,
                        crf: _selectedCrf,
                      ),
                      'ضغط حجم الفيديو',
                    );
                  },
            icon: const Icon(Icons.speed_rounded),
            label: const Text('تنفيذ الضغط'),
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.all(14),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConvertAndExtractPanel() {
    if (_importedVideoFile == null) return const SizedBox.shrink();

    return _sectionCard(
      title: 'تحويل الصيغة واستخراج MP3',
      icon: Icons.transform_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _targetFormat,
                  decoration: const InputDecoration(
                    labelText: 'صيغة الفيديو',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'mp4', child: Text('MP4')),
                    DropdownMenuItem(value: 'mov', child: Text('MOV')),
                    DropdownMenuItem(value: 'mkv', child: Text('MKV')),
                  ],
                  onChanged: _isProcessing
                      ? null
                      : (value) {
                          if (value != null) {
                            setState(() => _targetFormat = value);
                          }
                        },
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _isProcessing
                    ? null
                    : () {
                        _runVideoOperation(
                          () => FFmpegService.convertFormat(
                            input: _importedVideoFile!.path,
                            targetExt: _targetFormat,
                          ),
                          'تحويل صيغة الفيديو',
                        );
                      },
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('تحويل'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: accentColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 16,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          OutlinedButton.icon(
            onPressed: _isProcessing
                ? null
                : () {
                    _runVideoOperation(
                      () => FFmpegService.extractAudio(
                        videoPath: _importedVideoFile!.path,
                        targetExt: 'mp3',
                      ),
                      'استخراج الصوت بصيغة MP3',
                      reloadVideoPlayer: false,
                    );
                  },
            icon: const Icon(Icons.audiotrack_rounded),
            label: const Text('استخراج الصوت من الفيديو (MP3)'),
            style: OutlinedButton.styleFrom(
              foregroundColor: darkGreen,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickProjectSubtitles() async {
    if (_isProcessing || _isImporting) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final library = TranscriptLibrary(Directory(p.join(docs.path,'WE_CUT','transcript-projects')));
      final items = (await library.list()).where((item) =>
        item.draft.format == 'srt' && item.draft.text.trim().isNotEmpty ||
        !item.draft.edited && (item.draft.result?.segments.isNotEmpty ?? false)).toList();
      if (!mounted) return;
      final item = await showDialog<SavedTranscript>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('اختيار ترجمة من مشروع'),
        content:SizedBox(width:340,height:300,child:items.isEmpty?const Center(child:Text('لا توجد مشاريع بتوقيتات SRT')):ListView.builder(itemCount:items.length,itemBuilder:(_,i)=>ListTile(title:Text(items[i].name),onTap:()=>Navigator.pop(ctx,items[i])))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء'))],
      ));
      if (!mounted || item == null) return;
      final draft = item.draft;
      final text = draft.format == 'srt' ? draft.text : draft.result!.export('srt');
      final folder = await _getWorkspace('subtitles');
      final file = await File(p.join(folder.path,'project_'+DateTime.now().microsecondsSinceEpoch.toString()+'.srt')).writeAsString(text,flush:true);
      if (mounted) setState(() { _subtitlePath=file.path; _statusMessage='تم ربط ترجمة المشروع. تأكد من تطابقها مع توقيت الفيديو.'; _isError=false; });
    } catch (_) { if (mounted) _showError('تعذر تحميل ترجمة المشروع.'); }
  }

  Future<void> _pickSubtitles() async {
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['srt'], allowMultiple: false);
      if (!mounted || picked == null) return;
      final file = picked.files.single;
      if (file.path == null || file.size > 2 * 1024 * 1024) {
        _showError('اختر ملف SRT لا يتجاوز 2 ميجابايت.');
        return;
      }
      setState(() => _subtitlePath = file.path);
    } catch (e) {
      if (mounted) _showError('تعذر استيراد الترجمة: $e');
    }
  }

  Future<File> _renderSubtitles(bool preview) => FFmpegService.burnSubtitles(
    input: _importedVideoFile!.path, subtitlePath: _subtitlePath!,
    fontSize: _subtitleSize.round(), font: _subtitleFont,
    color: _subtitleColor, alignment: _subtitlePosition, preview: preview,
  );

  Future<void> _previewSubtitles() async {
    if (_isProcessing || _subtitlePath == null || _importedVideoFile == null) return;
    setState(() => _isProcessing = true);
    File? result;
    try {
      await _controller?.pause();
      result = await _renderSubtitles(true);
      if (!mounted) return;
      final previewFile = result;
      await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
        _FullscreenVideoPreview(videoFile: previewFile, initialPosition: Duration.zero)));
    } catch (e) {
      if (mounted) _showError('تعذر إنشاء المعاينة؛ تحقق من دعم مرشح الترجمة في FFmpeg: $e');
    } finally {
      if (result != null && await result.exists()) await result.delete();
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Widget _buildSubtitlePanel() {
    if (_importedVideoFile == null) return const SizedBox.shrink();
    return _sectionCard(title: 'الترجمة العربية على الفيديو', icon: Icons.subtitles_rounded,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('استورد ملف SRT مطابقاً لتوقيت الفيديو الحالي. المعاينة تعرض أول 10 ثوانٍ.'),
        OutlinedButton.icon(onPressed: _isProcessing ? null : _pickSubtitles,
          icon: const Icon(Icons.folder_open), label: Text(_subtitlePath == null ? 'استيراد SRT' : p.basename(_subtitlePath!))),
        OutlinedButton.icon(onPressed: _isProcessing || _isImporting ? null : _pickProjectSubtitles, icon: const Icon(Icons.folder_special), label: const Text('اختيار ترجمة من مكتبة المشاريع')),
        DropdownButton<String>(value: _subtitleFont, isExpanded: true,
          items: const [DropdownMenuItem(value:'Noto Naskh Arabic',child:Text('نسخ عربي (Noto)')),DropdownMenuItem(value:'Roboto',child:Text('خط النظام (Roboto)'))],
          onChanged: _isProcessing ? null : (v) {if(v != null) setState(() => _subtitleFont = v);}),
        Text('حجم الخط: ${_subtitleSize.round()}'),
        Slider(value:_subtitleSize,min:12,max:48,divisions:36,onChanged:_isProcessing ? null : (v)=>setState(()=>_subtitleSize=v)),
        DropdownButton<String>(value:_subtitleColor,isExpanded:true,
          items:const [DropdownMenuItem(value:'white',child:Text('أبيض')),DropdownMenuItem(value:'yellow',child:Text('أصفر')),DropdownMenuItem(value:'cyan',child:Text('سماوي'))],
          onChanged:_isProcessing ? null : (v){if(v!=null)setState(()=>_subtitleColor=v);}),
        DropdownButton<int>(value:_subtitlePosition,isExpanded:true,
          items:const [DropdownMenuItem(value:2,child:Text('أسفل')),DropdownMenuItem(value:5,child:Text('وسط')),DropdownMenuItem(value:8,child:Text('أعلى'))],
          onChanged:_isProcessing ? null : (v){if(v!=null)setState(()=>_subtitlePosition=v);}),
        OutlinedButton.icon(onPressed:_isProcessing || _subtitlePath==null ? null : _previewSubtitles,
          icon:const Icon(Icons.preview),label:const Text('معاينة قبل التصدير')),
        FilledButton.icon(onPressed:_isProcessing || _subtitlePath==null ? null : ()=>_runVideoOperation(()=>_renderSubtitles(false),'دمج الترجمة'),
          icon:const Icon(Icons.save),label:const Text('تصدير فيديو بالترجمة')),
      ]),
    );
  }

  Widget _buildStatusPanel() {
    if (_statusMessage.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _isError ? Colors.red.shade50 : Colors.green.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isError ? Colors.red.shade300 : Colors.green.shade300,
        ),
      ),
      child: Text(
        _statusMessage,
        textDirection: TextDirection.rtl,
        style: TextStyle(
          color: _isError ? Colors.red.shade900 : Colors.green.shade900,
          fontSize: 12,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة الفيديو'),
        backgroundColor: accentColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(tooltip:'مركز الاستعادة',onPressed:_isProcessing||_isImporting?null:_openRecoveryLibrary,icon:const Icon(Icons.restore)),
          IconButton(
            tooltip: 'تغيير وجهة الحفظ',
            onPressed: () => ExportDestinationService.chooseDestination(context),
            icon: const Icon(Icons.drive_file_move_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildImportPanel(),
              OutlinedButton.icon(onPressed:_isProcessing||_isImporting?null:_openRecoveryLibrary,icon:const Icon(Icons.folder_open),label:const Text('المشروعات والمسودات المستعادة')),
              _buildVideoPreviewPanel(),
              if (_importedVideoFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: FilledButton.icon(
                  onPressed: _isProcessing || _isImporting ? null : _openTimelineStudio,
                  icon: const Icon(Icons.view_timeline_outlined),
                  label: const Text('الخط الزمني متعدد المسارات'),
                ),
              ),
              _buildOriginalQualityPanel(),
              _buildTrimPanel(),
              _buildSubtitlePanel(),
              if (_importedVideoFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: OutlinedButton.icon(
                  onPressed: _isProcessing || _isImporting ? null : _openEffectsStudio,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('مكتبة المؤثرات البصرية'),
                ),
              ),
              if (_importedVideoFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: OutlinedButton.icon(
                  onPressed: _isProcessing || _isImporting ? null : _openLayerStudio,
                  icon: const Icon(Icons.layers_outlined),
                  label: const Text('استوديو الطبقات والنصوص'),
                ),
              ),
              if (_importedVideoFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: OutlinedButton.icon(
                  onPressed: _isProcessing || _isImporting ? null : _openSmartStudio,
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('المونتاج الذكي'),
                ),
              ),
              if (_importedVideoFile != null) Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: FilledButton.icon(
                  onPressed: _isProcessing || _isImporting ? null : _openProfessionalExport,
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('التصدير الاحترافي للفيديو الحالي'),
                ),
              ),
              _buildPlatformExportPanel(),
              _buildCompressPanel(),
              _buildConvertAndExtractPanel(),
              if (_isProcessing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(color: accentColor),
                const SizedBox(height: 8),
                const Text(
                  'جاري تنفيذ العملية على الفيديو...',
                  textAlign: TextAlign.center,
                ),
              ],
              _buildStatusPanel(),
              if (_processedOutputFile != null) ...[
                OutlinedButton.icon(
                  onPressed: _isProcessing || _publishedOutputFile == null ? null : () async {
                    try {
                      await Share.shareXFiles([XFile(_publishedOutputFile!.path)]);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المشاركة: $e')));
                    }
                  },
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة النسخة النهائية'),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                    ),
                    title: const Text('الملف المعالج جاهز'),
                    subtitle: Text(
                      p.basename(_processedOutputFile!.path),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              const Center(
                child: Text(
                  'WE CUT | Islamic Video Studio',
                  style: TextStyle(
                    color: Colors.grey,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FullscreenVideoPreview extends StatefulWidget {
  const _FullscreenVideoPreview({
    required this.videoFile,
    required this.initialPosition,
  });

  final File videoFile;
  final Duration initialPosition;

  @override
  State<_FullscreenVideoPreview> createState() => _FullscreenVideoPreviewState();
}

class _FullscreenVideoPreviewState extends State<_FullscreenVideoPreview> {
  late VideoPlayerController _controller;
  late final File _sourceFile;
  bool _ready = false;
  bool _isChangingQuality = false;
  String? _error;
  String _quality = 'original';
  double _volume = 1;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _sourceFile = widget.videoFile;
    _controller = VideoPlayerController.file(_sourceFile);
    _controller.addListener(_onTick);
    _initialize();
  }

  void _onTick() {
    if (!mounted || !_controller.value.isInitialized) return;
    setState(() {
      _position = _controller.value.position;
      _duration = _controller.value.duration;
    });
  }

  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      await _controller.setVolume(_volume);
      if (widget.initialPosition > Duration.zero) {
        await _controller.seekTo(widget.initialPosition);
      }
      if (!mounted) return;
      setState(() {
        _ready = true;
        _position = _controller.value.position;
        _duration = _controller.value.duration;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _changeQuality(String? quality) async {
    if (quality == null || quality == _quality || _isChangingQuality) return;
    if (quality == 'original') {
      await _replaceController(_sourceFile, quality);
      return;
    }

    final dimensions = quality == '480'
        ? const [854, 480]
        : const [1280, 720];
    setState(() {
      _isChangingQuality = true;
      _error = null;
    });

    try {
      final proxy = await FFmpegService.createVideoPreviewProxy(
        input: _sourceFile.path,
        maxWidth: dimensions[0],
        maxHeight: dimensions[1],
      );
      if (!mounted) return;
      await _replaceController(proxy, quality);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تجهيز نسخة المعاينة: $e';
        _isChangingQuality = false;
      });
    }
  }

  Future<void> _replaceController(File file, String quality) async {
    final old = _controller;
    final position = old.value.isInitialized ? old.value.position : Duration.zero;
    final wasPlaying = old.value.isInitialized && old.value.isPlaying;
    old.removeListener(_onTick);
    await old.dispose();

    final next = VideoPlayerController.file(file);
    _controller = next;
    next.addListener(_onTick);

    try {
      await next.initialize();
      await next.setVolume(_volume);
      final safePosition = position < next.value.duration
          ? position
          : Duration.zero;
      await next.seekTo(safePosition);
      if (wasPlaying) await next.play();
      if (!mounted) return;
      setState(() {
        _quality = quality;
        _ready = true;
        _isChangingQuality = false;
        _error = null;
        _position = next.value.position;
        _duration = next.value.duration;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر تشغيل جودة المعاينة المختارة: $e';
        _isChangingQuality = false;
      });
    }
  }

  Future<void> _seekBy(int seconds) async {
    if (!_ready || _duration <= Duration.zero) return;
    final target = _position + Duration(seconds: seconds);
    final clamped = target < Duration.zero
        ? Duration.zero
        : target > _duration
            ? _duration
            : target;
    await _controller.seekTo(clamped);
  }

  String _formatTime(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = value.inHours;
    return hours > 0
        ? '${hours.toString().padLeft(2, '0')}:$minutes:$seconds'
        : '$minutes:$seconds';
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds.toDouble()
        : 1.0;
    final currentMs = _position.inMilliseconds
        .toDouble()
        .clamp(0.0, maxMs)
        .toDouble();

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('معاينة الفيديو'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: DropdownButton<String>(
              value: _quality,
              dropdownColor: const Color(0xFF202020),
              style: const TextStyle(color: Colors.white),
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(
                  value: 'original',
                  child: Text('الأصلية'),
                ),
                DropdownMenuItem(value: '720', child: Text('720p')),
                DropdownMenuItem(value: '480', child: Text('480p')),
              ],
              onChanged: _isChangingQuality ? null : _changeQuality,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.white),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : !_ready || _isChangingQuality
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: Colors.white),
                        SizedBox(height: 12),
                        Text(
                          'جاري تجهيز المعاينة...',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: _controller.value.aspectRatio > 0
                                ? _controller.value.aspectRatio
                                : 16 / 9,
                            child: VideoPlayer(_controller),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Slider(
                              value: currentMs,
                              min: 0,
                              max: maxMs,
                              activeColor: const Color(0xFF4A91C2),
                              inactiveColor: Colors.white24,
                              onChanged: (value) => _controller.seekTo(
                                Duration(milliseconds: value.round()),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _formatTime(_position),
                                  style: const TextStyle(color: Colors.white70),
                                ),
                                Text(
                                  _formatTime(_duration),
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                IconButton(
                                  tooltip: 'الرجوع 10 ثوانٍ',
                                  onPressed: () => _seekBy(-10),
                                  color: Colors.white,
                                  icon: const Icon(Icons.replay_10_rounded),
                                  iconSize: 34,
                                ),
                                const SizedBox(width: 22),
                                IconButton(
                                  tooltip: _controller.value.isPlaying
                                      ? 'إيقاف مؤقت'
                                      : 'تشغيل',
                                  onPressed: () {
                                    _controller.value.isPlaying
                                        ? _controller.pause()
                                        : _controller.play();
                                  },
                                  color: Colors.white,
                                  iconSize: 52,
                                  icon: Icon(
                                    _controller.value.isPlaying
                                        ? Icons.pause_circle_filled_rounded
                                        : Icons.play_circle_fill_rounded,
                                  ),
                                ),
                                const SizedBox(width: 22),
                                IconButton(
                                  tooltip: 'التقديم 10 ثوانٍ',
                                  onPressed: () => _seekBy(10),
                                  color: Colors.white,
                                  icon: const Icon(Icons.forward_10_rounded),
                                  iconSize: 34,
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Icon(
                                  Icons.volume_down_rounded,
                                  color: Colors.white70,
                                ),
                                Expanded(
                                  child: Slider(
                                    value: _volume,
                                    min: 0,
                                    max: 1,
                                    activeColor: const Color(0xFF4A91C2),
                                    onChanged: (value) {
                                      setState(() => _volume = value);
                                      _controller.setVolume(value);
                                    },
                                  ),
                                ),
                                const Icon(
                                  Icons.volume_up_rounded,
                                  color: Colors.white70,
                                ),
                              ],
                            ),
                            Text(
                              _quality == 'original'
                                  ? 'المعاينة بالدقة الأصلية'
                                  : 'نسخة معاينة مخفّضة إلى ${_quality}p — ملف التصدير الأصلي لا يتأثر',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}

