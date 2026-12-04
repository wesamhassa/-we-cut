import 'time_range_dialog.dart';
import 'dart:async';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/ffmpeg_service.dart';
import '../services/media_import_service.dart';
import '../services/export_destination_service.dart';

class SharedPanelScreen extends StatefulWidget {
  const SharedPanelScreen({super.key});

  @override
  State<SharedPanelScreen> createState() => _SharedPanelScreenState();
}

class _SharedPanelScreenState extends State<SharedPanelScreen> {
  final TextEditingController _textController = TextEditingController(
    text: '﴿ أَلَا بِذِكْرِ اللَّهِ تَطْمَئِنُّ الْقُلُوبُ ﴾',
  );

  final List<File> _videosToMerge = [];
  File? _baseVideoFile;
  File? _audioTrackFile;
  File? _exportedFile;
  RangeValues? _videoRange, _audioRange;

  String _baseVideoName = '';
  String _audioTrackName = '';
  double _audioVolume = 1.0;
  bool _keepOriginalVideoAudio = false;
  double _originalVideoVolume = 0.25;

  bool _isImporting = false;
  bool _isProcessing = false;
  String _statusMessage = '';
  bool _isError = false;

  static const Color accentColor = Color(0xFF4A91C2);

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<Directory> _getWorkspace(String folder) async {
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(docs.path, 'WE_CUT', folder));

    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  Future<File> _copyPickedFileToWorkspace(
    PlatformFile picked, {
    required String folder,
    required String prefix,
    required String fallbackExt,
  }) {
    return MediaImportService.importPickedFile(
      pickedFile: picked,
      subFolder: folder,
      prefix: prefix,
      fallbackExtension: fallbackExt,
    );
  }

  Future<void> _pickMultipleVideos() async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
        withData: false,
      );

      if (res == null || res.files.isEmpty) return;

      final copiedList = <File>[];
      for (final picked in res.files) {
        final safeFile = await _copyPickedFileToWorkspace(
          picked,
          folder: 'video',
          prefix: 'clip',
          fallbackExt: '.mp4',
        );
        copiedList.add(safeFile);
      }

      if (!mounted) return;
      setState(() {
        _videosToMerge.addAll(copiedList);
        _statusMessage = 'تمت إضافة ${copiedList.length} مقطع فيديو للدمج.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر استيراد مقاطع الفيديو:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  Future<void> _pickBaseVideo() async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
        withData: false,
      );

      if (res == null || res.files.isEmpty) return;

      final picked = res.files.single;
      final safeFile = await _copyPickedFileToWorkspace(
        picked,
        folder: 'video',
        prefix: 'base',
        fallbackExt: '.mp4',
      );

      if (!mounted) return;
      setState(() {
        _baseVideoFile = safeFile;
        _videoRange = null;
        _baseVideoName = picked.name;
        _statusMessage = 'تم تجهيز الفيديو الأساسي بنجاح.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر استيراد الفيديو الأساسي:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  Future<void> _pickAudioTrack() async {
    if (_isImporting || _isProcessing) return;

    setState(() {
      _isImporting = true;
      _statusMessage = '';
      _isError = false;
    });

    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac', 'alac', 'amr', 'awb', 'wma', 'aiff', 'aif', 'ac3', 'eac3', '3gp', '3ga', 'oga', 'mka', 'caf', 'mp2', 'm4b', 'aifc', 'au', 'weba'],
        allowMultiple: false,
        withData: true,
      );

      if (res == null || res.files.isEmpty) return;

      final picked = res.files.single;
      final safeFile = await _copyPickedFileToWorkspace(
        picked,
        folder: 'audio',
        prefix: 'track',
        fallbackExt: '.mp3',
      );

      if (!mounted) return;
      setState(() {
        _audioTrackFile = safeFile;
        _audioRange = null;
        _audioTrackName = picked.name;
        _statusMessage = 'تم تجهيز المسار الصوتي بنجاح.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'تعذر استيراد الملف الصوتي:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  Future<void> _runSharedOperation(
    Future<File> Function() action,
    String title,
  ) async {
    if (_isProcessing) return;

    setState(() {
      _isProcessing = true;
      _statusMessage = 'جاري $title... يرجى الانتظار';
      _isError = false;
    });

    try {
      if (!await ExportDestinationService.ensureConfigured(context)) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار وجهة الحفظ.');
        return;
      }
      final resultFile = await action();
      final savedLocation = await ExportDestinationService.save(context, resultFile);
      if (savedLocation == null) {
        if (mounted) setState(() => _statusMessage = 'أُلغي اختيار الملف في منتقي النظام.');
        return;
      }
      final savedFile = resultFile;

      if (!mounted) return;
      setState(() {
        _exportedFile = savedFile;
        _statusMessage = 'تم $title بنجاح.\nمكان الحفظ:\n$savedLocation';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'حدث خطأ أثناء $title:\n$e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _previewAudio(File file) async {
    final player = AudioPlayer();
    try {
      await player.setFilePath(file.path);
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('معاينة الصوت'),
        content: StreamBuilder<Duration>(stream: player.positionStream, builder: (context, snapshot) {
          final max = (player.duration?.inMilliseconds ?? 1).clamp(1, 2147483647).toDouble();
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Slider(value: (snapshot.data?.inMilliseconds ?? 0).toDouble().clamp(0.0, max).toDouble(), max: max, onChanged: (v) => player.seek(Duration(milliseconds: v.round()))),
            StreamBuilder<bool>(stream: player.playingStream, builder: (context, state) => IconButton(icon: Icon(state.data == true ? Icons.pause : Icons.play_arrow), onPressed: () async {
              if (player.playing) { await player.pause(); } else { if (player.processingState == ProcessingState.completed) await player.seek(Duration.zero); unawaited(player.play()); }
            })),
          ]);
        }),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت معاينة الصوت: $e')));
    } finally { await player.dispose(); }
  }

  Future<void> _previewVideo(File file) async {
    final player = VideoPlayerController.file(file);
    try {
      await player.initialize();
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('معاينة الفيديو'),
        content: ValueListenableBuilder<VideoPlayerValue>(valueListenable: player, builder: (context, value, child) => Column(mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(player)),
          VideoProgressIndicator(player, allowScrubbing: true),
          IconButton(icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow), onPressed: () async {
            if (value.isPlaying) { await player.pause(); } else { if (value.position >= value.duration) await player.seekTo(Duration.zero); await player.play(); }
          }),
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ));
    } finally { await player.dispose(); }
  }

  Future<void> _editMergeRange(bool video) async {
    final file = video ? _baseVideoFile : _audioTrackFile;
    if (file == null || _isProcessing || _isImporting) return;
    Duration? duration;
    setState(() => _isImporting = true);
    try {
      if (video) {
        final controller = VideoPlayerController.file(file);
        try { await controller.initialize(); duration = controller.value.duration; }
        finally { await controller.dispose(); }
      } else {
        final player = AudioPlayer();
        try { duration = await player.setFilePath(file.path); }
        finally { await player.dispose(); }
      }
      if (!mounted) return;
      final max = duration?.inMilliseconds.toDouble() ?? 0.0;
      if (max <= 0) throw Exception('تعذر تحديد مدة الملف');
      final range = await editTimeRange(context, (video ? _videoRange : _audioRange) ?? RangeValues(0, max), max);
      if (mounted && range != null) setState(() { if (video) { _videoRange = range; } else { _audioRange = range; } });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تحديد التوقيت: $e')));
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  String _rangeLabel(RangeValues? range) {
    if (range == null) return 'الملف كامل';
    String fmt(double ms) {
      final d = Duration(milliseconds: ms.round());
      return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}.${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
    }
    return '${fmt(range.start)} — ${fmt(range.end)}';
  }

  Future<File> _mergeCurrent() async {
    final video = _baseVideoFile!;
    final audio = _audioTrackFile!;
    final vr = _videoRange, ar = _audioRange;
    File? cutVideo, cutAudio;
    try {
      if (vr != null) cutVideo = await FFmpegService.trimVideo(input: video.path, start: Duration(milliseconds: vr.start.round()), end: Duration(milliseconds: vr.end.round()));
      if (ar != null) cutAudio = await FFmpegService.trimAudio(input: audio.path, start: Duration(milliseconds: ar.start.round()), end: Duration(milliseconds: ar.end.round()));
      return await FFmpegService.mergeAudioToVideo(videoPath: (cutVideo ?? video).path, audioPath: (cutAudio ?? audio).path, audioVolume: _audioVolume, keepOriginalVideoAudio: _keepOriginalVideoAudio, originalAudioVolume: _originalVideoVolume);
    } finally {
      try { await cutVideo?.delete(); } catch (_) {}
      try { await cutAudio?.delete(); } catch (_) {}
    }
  }

  Future<void> _previewMerge() async {
    if (_isProcessing || _baseVideoFile == null || _audioTrackFile == null) return;
    setState(() => _isProcessing = true);
    File? preview;
    try {
      preview = await _mergeCurrent();
      if (mounted) await _previewVideo(preview);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت معاينة الدمج: $e')));
    } finally {
      if (preview != null) { try { await preview.delete(); } catch (_) {} }
      if (mounted) setState(() => _isProcessing = false);
    }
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة الدمج والتصميم'),
        backgroundColor: accentColor,
        foregroundColor: Colors.white,
        actions: [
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
              _sectionCard(
                title: '1. دمج مقاطع فيديو متعددة',
                icon: Icons.video_collection_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ElevatedButton.icon(
                      onPressed: (_isImporting || _isProcessing)
                          ? null
                          : _pickMultipleVideos,
                      icon: const Icon(Icons.add_to_queue_rounded),
                      label: const Text('إضافة مقاطع فيديو للدمج'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                    if (_videosToMerge.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ...List.generate(_videosToMerge.length, (index) {
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: accentColor,
                            child: Text(
                              '${index + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          title: Text(
                            p.basename(_videosToMerge[index].path),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              color: Colors.red,
                            ),
                            onPressed: _isProcessing
                                ? null
                                : () {
                                    setState(() {
                                      _videosToMerge.removeAt(index);
                                    });
                                  },
                          ),
                        );
                      }),
                      if (_videosToMerge.length >= 2)
                        ElevatedButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : () => _runSharedOperation(
                                    () => FFmpegService.mergeVideos(
                                      inputs: _videosToMerge
                                          .map((f) => f.path)
                                          .toList(),
                                    ),
                                    'دمج المقاطع',
                                  ),
                          icon: const Icon(Icons.merge_type_rounded),
                          label: Text(
                            'دمج (${_videosToMerge.length}) مقاطع الآن',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4A91C2),
                            foregroundColor: Colors.white,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              _sectionCard(
                title: '2. مسار الفيديو والصوت المستقل',
                icon: Icons.music_video_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      onPressed: (_isImporting || _isProcessing)
                          ? null
                          : _pickBaseVideo,
                      icon: const Icon(Icons.movie_rounded),
                      label: Text(
                        _baseVideoFile == null
                            ? 'اختر الفيديو الأساسي'
                            : 'الفيديو: $_baseVideoName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: (_isImporting || _isProcessing)
                          ? null
                          : _pickAudioTrack,
                      icon: const Icon(Icons.audiotrack_rounded),
                      label: Text(
                        _audioTrackFile == null
                            ? 'اختر التلاوة أو المقطع الصوتي'
                            : 'الصوت: $_audioTrackName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _baseVideoFile == null) ? null : () async { try { await _previewVideo(_baseVideoFile!); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت معاينة الفيديو: $e'))); } }, icon: const Icon(Icons.play_circle_outline), label: const Text('معاينة الفيديو الأصلي')),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _audioTrackFile == null) ? null : () => _previewAudio(_audioTrackFile!), icon: const Icon(Icons.headphones), label: const Text('معاينة الصوت الأصلي')),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _baseVideoFile == null || _audioTrackFile == null) ? null : _previewMerge, icon: const Icon(Icons.preview), label: const Text('معاينة الدمج قبل التصدير')),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _baseVideoFile == null) ? null : () => _editMergeRange(true), icon: const Icon(Icons.timer), label: Text('توقيت الفيديو: ${_rangeLabel(_videoRange)}')),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _audioTrackFile == null) ? null : () => _editMergeRange(false), icon: const Icon(Icons.timer), label: Text('توقيت الصوت: ${_rangeLabel(_audioRange)}')),
                    TextButton(onPressed: (_isProcessing || _isImporting) ? null : () => setState(() { _videoRange = null; _audioRange = null; }), child: const Text('استخدام الملفات كاملة')),
                    if (_baseVideoFile != null && _audioTrackFile != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        'مستوى صوت التلاوة: ${(_audioVolume * 100).toInt()}%',
                        style: const TextStyle(fontSize: 13),
                      ),
                      Slider(
                        value: _audioVolume,
                        min: 0.0,
                        max: 2.0,
                        activeColor: accentColor,
                        onChanged: _isProcessing
                            ? null
                            : (v) => setState(() => _audioVolume = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'إبقاء الصوت الأصلي للفيديو في الخلفية',
                          style: TextStyle(fontSize: 13),
                        ),
                        value: _keepOriginalVideoAudio,
                        activeColor: accentColor,
                        onChanged: _isProcessing
                            ? null
                            : (val) =>
                                setState(() => _keepOriginalVideoAudio = val),
                      ),
                      if (_keepOriginalVideoAudio) ...[
                        Text(
                          'مستوى صوت الفيديو الأصلي: ${(_originalVideoVolume * 100).toInt()}%',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Slider(
                          value: _originalVideoVolume,
                          min: 0.0,
                          max: 1.0,
                          activeColor: accentColor,
                          onChanged: _isProcessing
                              ? null
                              : (v) => setState(() => _originalVideoVolume = v),
                        ),
                      ],

                      ElevatedButton.icon(
                        onPressed: (_isProcessing || _isImporting)
                            ? null
                            : () => _runSharedOperation(
                                  _mergeCurrent,
                                  'دمج الصوت مع الفيديو',
                                ),
                        icon: const Icon(Icons.layers_rounded),
                        label: const Text('تصدير الفيديو النهائي'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentColor,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              _sectionCard(
                title: '3. مسار النصوص والآيات القرآنية',
                icon: Icons.text_fields_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _textController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        labelText: 'الآية القرآنية أو الذكر',
                        hintText: 'اكتب النص المراد إضافته على الفيديو...',
                      ),
                    ),
                    const SizedBox(height: 10),
                    ElevatedButton.icon(
                      onPressed: (_isProcessing || _baseVideoFile == null)
                          ? null
                          : () {
                              final txt = _textController.text.trim();
                              if (txt.isEmpty) return;
                              _runSharedOperation(
                                () => FFmpegService.addTextToVideo(
                                  input: _baseVideoFile!.path,
                                  text: txt,
                                ),
                                'إضافة النص على الفيديو',
                              );
                            },
                      icon: const Icon(Icons.auto_fix_high_rounded),
                      label: const Text('إضافة النص فوق الفيديو الأساسي'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ],
                ),
              ),
              if (_isProcessing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(color: accentColor),
                const SizedBox(height: 8),
                const Text(
                  'جاري تنفيذ عملية الدمج والتصدير...',
                  textAlign: TextAlign.center,
                ),
              ],
              if (_statusMessage.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _isError ? Colors.red.shade50 : const Color(0xFFEAF4FA),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color:
                          _isError ? Colors.red.shade300 : const Color(0xFFC6A15B),
                    ),
                  ),
                  child: Text(
                    _statusMessage,
                    textDirection: TextDirection.rtl,
                    style: TextStyle(
                      color:
                          _isError ? Colors.red.shade900 : const Color(0xFF285E83),
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              if (_exportedFile != null) ...[
                OutlinedButton.icon(
                  onPressed: _isProcessing ? null : () async {
                    try {
                      await Share.shareXFiles([XFile(_exportedFile!.path)]);
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذرت المشاركة: $e')));
                    }
                  },
                  icon: const Icon(Icons.share),
                  label: const Text('مشاركة ونشر الملف'),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.check_circle,
                      color: Colors.green,
                    ),
                    title: const Text('الملف النهائي جاهز'),
                    subtitle: Text(p.basename(_exportedFile!.path)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

