import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../services/ffmpeg_service.dart';
import '../services/media_import_service.dart';

class VideoPanelScreen extends StatefulWidget {
  const VideoPanelScreen({super.key});

  @override
  State<VideoPanelScreen> createState() => _VideoPanelScreenState();
}

class _VideoPanelScreenState extends State<VideoPanelScreen> {
  VideoPlayerController? _controller;

  File? _importedVideoFile;
  File? _processedOutputFile;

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
  String _targetFormat = 'mp4';
  String _platformPreset = 'reels';
  bool _cropToFill = true;

  static const Map<String, Map<String, Object>> _platformPresets = {
    'reels': {'label': 'Full HD رأسي — Reels / TikTok / Shorts', 'width': 1080, 'height': 1920},
    'story': {'label': 'Full HD رأسي — Stories', 'width': 1080, 'height': 1920},
    'feed': {'label': 'Full HD — منشور عمودي', 'width': 1080, 'height': 1350},
    'square': {'label': 'Full HD — منشور مربع', 'width': 1080, 'height': 1080},
    'youtube': {'label': 'Full HD أفقي — YouTube', 'width': 1920, 'height': 1080},
    'facebook': {'label': 'HD أفقي — Facebook', 'width': 1280, 'height': 720},
  };

  static const Color accentColor = Color(0xFF4A91C2);
  static const Color darkGreen = Color(0xFF285E83);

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

  Future<void> _importVideo({bool allowAnyFallback = false}) async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final result = await FilePicker.platform.pickFiles(
        type: allowAnyFallback ? FileType.any : FileType.video,
        allowMultiple: false,
        withData: false,
      );

      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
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
    if (file == null || _isProcessing) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenVideoPreview(videoFile: file),
      ),
    );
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

  Future<File> _saveExport(File source) async {
    final directory = await _getWorkspace('exports');
    final destination = File(p.join(directory.path, p.basename(source.path)));

    if (p.equals(source.path, destination.path)) {
      return source;
    }

    await source.copy(destination.path);
    if (!await destination.exists() || await destination.length() == 0) {
      throw Exception('تعذر حفظ الملف الناتج في مجلد التصدير.');
    }

    return destination;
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
      await _controller?.pause();

      final result = await operation();
      if (!await result.exists() || await result.length() == 0) {
        throw Exception('لم ينتج محرك المعالجة ملفاً صالحاً.');
      }

      final savedFile = await _saveExport(result);

      if (reloadVideoPlayer) {
        await _loadVideoIntoPlayer(savedFile);
        _importedVideoFile = savedFile;
        _originalFileName = p.basename(savedFile.path);
      }

      if (!mounted) return;
      setState(() {
        _processedOutputFile = savedFile;
        _statusMessage =
            'تم $actionLabel بنجاح.\nمكان الحفظ:\n${savedFile.path}';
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
                    FittedBox(\n                      fit: BoxFit.contain,\n                      child: SizedBox(\n                        width: ctrl.value.size.width,\n                        height: ctrl.value.size.height,\n                        child: VideoPlayer(ctrl),\n                      ),\n                    ),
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
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildImportPanel(),
              _buildVideoPreviewPanel(),
              _buildTrimPanel(),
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
}\n
class _FullscreenVideoPreview extends StatefulWidget {
  const _FullscreenVideoPreview({required this.videoFile});

  final File videoFile;

  @override
  State<_FullscreenVideoPreview> createState() => _FullscreenVideoPreviewState();
}

class _FullscreenVideoPreviewState extends State<_FullscreenVideoPreview> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.videoFile);
    _controller.addListener(_onTick);
    _initialize();
  }

  void _onTick() {\n    if (mounted) setState(() {});\n  }\n\n  Future<void> _initialize() async {
    try {
      await _controller.initialize();
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('معاينة الفيديو — Full HD'),
      ),
      body: Center(
        child: _error != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'تعذر تشغيل المعاينة: $_error',
                  style: const TextStyle(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
              )
            : !_ready
                ? const CircularProgressIndicator(color: Colors.white)
                : AspectRatio(
                    aspectRatio: _controller.value.aspectRatio > 0
                        ? _controller.value.aspectRatio
                        : 16 / 9,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        VideoPlayer(_controller),
                        IconButton(
                          onPressed: () {
                            setState(() {
                              _controller.value.isPlaying
                                  ? _controller.pause()
                                  : _controller.play();
                            });
                          },
                          iconSize: 64,
                          color: Colors.white,
                          icon: Icon(
                            _controller.value.isPlaying
                                ? Icons.pause_circle_filled
                                : Icons.play_circle_fill,
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}
