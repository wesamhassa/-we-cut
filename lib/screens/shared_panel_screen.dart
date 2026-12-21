import 'time_range_dialog.dart';
import 'professional_export_screen.dart';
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
import '../services/merge_project_store.dart';
import '../services/export_destination_service.dart';

class SharedPanelScreen extends StatefulWidget {
  const SharedPanelScreen({super.key});

  @override
  State<SharedPanelScreen> createState() => _SharedPanelScreenState();
}

class _SharedPanelScreenState extends State<SharedPanelScreen>
    with WidgetsBindingObserver {
  static const _defaultText = '﴿ أَلَا بِذِكْرِ اللَّهِ تَطْمَئِنُّ الْقُلُوبُ ﴾';
  final TextEditingController _textController = TextEditingController(text: _defaultText);
  MergeProjectStore? _projectStore;
  Timer? _draftTimer;
  bool _projectLoading = true;
  bool _draftAvailable = false;
  bool _draftDirty = false;
  bool _disposing = false;
  int _draftRevision = 0;
  String _draftStatus = 'جاري استعادة المشروع…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeProjects());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      unawaited(_flushDraft());
    }
  }

  Future<void> _initializeProjects() async {
    try {
      final directory = await _getWorkspace('merge_projects');
      final store = MergeProjectStore(directory);
      if (!mounted) return;
      _projectStore = store;
      final draft = await store.loadDraft();
      if (!mounted) return;
      if (draft != null) {
        final missing = await _applyProject(draft);
        if (!mounted) return;
        setState(() => _draftStatus = missing == 0
            ? 'تمت استعادة آخر جلسة تحرير'
            : 'تمت استعادة الجلسة؛ $missing ملف غير متاح. أعد استيراده.');
      } else {
        setState(() => _draftStatus = 'الحفظ التلقائي جاهز');
      }
      _draftAvailable = true;
    } catch (_) {
      if (!mounted) return;
      // Never silently replace a corrupt/unreadable prior draft.
      _projectStore ??= await _tryProjectStore();
      if (!mounted) return;
      setState(() => _draftStatus = 'تعذرت استعادة المسودة. احفظ نسخة باسم أو ابدأ مشروعًا جديدًا.');
    } finally {
      if (mounted) setState(() => _projectLoading = false);
    }
  }

  Future<MergeProjectStore?> _tryProjectStore() async {
    try { return MergeProjectStore(await _getWorkspace('merge_projects')); }
    catch (_) { return null; }
  }

  MergeProject _snapshot(String name) => MergeProject(
    name: name, updatedAt: DateTime.now(), data: {
      'videos': _videosToMerge.map((f) => f.path).toList(),
      'baseVideo': _baseVideoFile?.path, 'audioTrack': _audioTrackFile?.path,
      'baseName': _baseVideoName, 'audioName': _audioTrackName,
      'videoRange': _videoRange == null ? null : [_videoRange!.start, _videoRange!.end],
      'audioRange': _audioRange == null ? null : [_audioRange!.start, _audioRange!.end],
      'audioVolume': _audioVolume, 'originalVolume': _originalVideoVolume,
      'keepOriginal': _keepOriginalVideoAudio, 'text': _textController.text,
    },
  );

  Future<int> _applyProject(MergeProject project) async {
    final data = project.data;
    var missing = 0;
    Future<File?> available(Object? path) async {
      if (path == null) return null;
      try {
        final f = File(path as String);
        if (await MediaImportService.isInsideAppWorkspace(f.path) &&
            await f.exists() && await f.length() > 0) return f;
      } catch (_) {}
      missing++;
      return null;
    }
    final videos = <File>[];
    for (final path in data['videos'] as List) {
      final f = await available(path);
      if (f != null) videos.add(f);
    }
    final video = await available(data['baseVideo']);
    final audio = await available(data['audioTrack']);
    RangeValues? range(String key) {
      final value = data[key] as List?;
      return value == null ? null : RangeValues(
        (value[0] as num).toDouble(), (value[1] as num).toDouble());
    }
    if (!mounted) return missing;
    setState(() {
      _videosToMerge..clear()..addAll(videos);
      _baseVideoFile = video;
      _audioTrackFile = audio;
      _baseVideoName = video == null ? '' : data['baseName'] as String;
      _audioTrackName = audio == null ? '' : data['audioName'] as String;
      _videoRange = video == null ? null : range('videoRange');
      _audioRange = audio == null ? null : range('audioRange');
      _audioVolume = (data['audioVolume'] as num).toDouble();
      _originalVideoVolume = (data['originalVolume'] as num).toDouble();
      _keepOriginalVideoAudio = data['keepOriginal'] as bool;
      _textController.text = data['text'] as String;
      _exportedFile = null;
      _statusMessage = '';
      _isError = false;
    });
    return missing;
  }

  void _projectChange(VoidCallback change) {
    setState(change);
    _scheduleDraft();
  }

  void _scheduleDraft() {
    if (!_draftAvailable || _disposing) return;
    _draftDirty = true;
    _draftRevision++;
    _draftTimer?.cancel();
    if (_draftStatus != 'تعديلات قيد الحفظ…') {
      setState(() => _draftStatus = 'تعديلات قيد الحفظ…');
    }
    _draftTimer = Timer(const Duration(milliseconds: 500), () => unawaited(_flushDraft()));
  }

  Future<bool> _flushDraft({bool notify = true}) async {
    _draftTimer?.cancel();
    if (!_draftAvailable || !_draftDirty || _projectStore == null) return !_draftDirty;
    final revision = _draftRevision;
    _draftDirty = false;
    try {
      await _projectStore!.saveDraft(_snapshot('مسودة تلقائية'));
      if (notify && mounted && !_disposing && revision == _draftRevision) {
        setState(() => _draftStatus = 'تم الحفظ التلقائي');
      }
      return true;
    } catch (_) {
      if (revision == _draftRevision) {
        _draftDirty = true;
        if (notify && mounted && !_disposing) {
          setState(() => _draftStatus = 'تعذر الحفظ التلقائي؛ احفظ نسخة باسم أو حاول مجددًا.');
        }
      }
      return false;
    }
  }

  Future<bool> _confirmReplace() async {
    return await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تغيير جلسة التحرير'),
      content: const Text('سيتم استبدال المسودة الحالية. يمكنك إلغاء العملية وحفظ نسخة باسم أولًا. لن تُحذف الوسائط أو المشاريع المحفوظة.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('متابعة')),
      ],
    )) == true;
  }

  Future<void> _saveNamedProject() async {
    final store = _projectStore ?? await _tryProjectStore();
    if (!mounted || store == null) return;
    final name = await showDialog<String>(context: context, builder: (ctx) {
      var input = '';
      return AlertDialog(
        title: const Text('حفظ نسخة من المشروع'),
        content: TextField(autofocus: true, maxLength: 100,
          onChanged: (value) => input = value,
          decoration: const InputDecoration(labelText: 'اسم المشروع')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            if (input.trim().isNotEmpty) Navigator.pop(ctx, input.trim());
          }, child: const Text('حفظ')),
        ],
      );
    });
    if (!mounted || name == null) return;
    setState(() => _projectLoading = true);
    try {
      await store.saveCopy(_snapshot(name));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم حفظ المشروع: $name')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر حفظ نسخة المشروع. تحقق من مساحة التخزين.')));
    } finally {
      if (mounted) setState(() => _projectLoading = false);
    }
  }

  Future<void> _openSavedProjects() async {
    final store = _projectStore ?? await _tryProjectStore();
    if (!mounted || store == null) return;
    setState(() => _projectLoading = true);
    try {
      final listing = await store.list();
      if (!mounted) return;
      final selected = await showDialog<MergeProject>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('مشروعات محفوظة'),
        content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (listing.unreadable > 0) Text('تعذرت قراءة ${listing.unreadable} نسخة؛ لم تُحذف.'),
            if (listing.projects.isEmpty) const Text('لا توجد مشروعات محفوظة بعد.'),
            for (final item in listing.projects)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: Text(item.name),
                subtitle: Text(item.updatedAt.toLocal().toString().split('.').first),
                onTap: () => Navigator.pop(ctx, item),
              ),
          ],
        ))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
      ));
      if (!mounted || selected == null || !await _confirmReplace() || !mounted) return;
      await _flushDraft();
      if (!mounted) return;
      final missing = await _applyProject(selected);
      if (!mounted) return;
      _projectStore = store;
      _draftAvailable = true;
      _scheduleDraft();
      await _flushDraft();
      if (mounted && missing > 0) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$missing ملف غير متاح؛ أعد استيراده. النسخة المحفوظة الأصلية باقية.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر فتح المشروع المحفوظ.')));
    } finally {
      if (mounted) setState(() => _projectLoading = false);
    }
  }

  Future<void> _newProject() async {
    if (!await _confirmReplace() || !mounted) return;
    setState(() => _projectLoading = true);
    try {
      final store = _projectStore ?? await _tryProjectStore();
      if (!mounted || store == null) return;
      await _flushDraft();
      if (!mounted) return;
      _projectStore = store;
      _draftAvailable = true;
      _projectChange(() {
        _videosToMerge.clear();
        _baseVideoFile = null; _audioTrackFile = null; _exportedFile = null;
        _baseVideoName = ''; _audioTrackName = '';
        _videoRange = null; _audioRange = null;
        _audioVolume = 1.0; _originalVideoVolume = 0.25;
        _keepOriginalVideoAudio = false;
        _textController.text = _defaultText;
        _statusMessage = ''; _isError = false;
      });
      await _flushDraft();
    } finally {
      if (mounted) setState(() => _projectLoading = false);
    }
  }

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
    WidgetsBinding.instance.removeObserver(this);
    _disposing = true;
    _draftTimer?.cancel();
    unawaited(_flushDraft(notify: false));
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
      _projectChange(() {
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
      _projectChange(() {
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
      _projectChange(() {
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
      if (mounted && range != null) _projectChange(() { if (video) { _videoRange = range; } else { _audioRange = range; } });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر تحديد التوقيت: $e')));
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<double> _trackDuration(File file, bool video) async {
    if (video) {
      final player = VideoPlayerController.file(file);
      try {
        await player.initialize();
        return player.value.duration.inMilliseconds.toDouble();
      } finally {
        await player.dispose();
      }
    }
    final player = AudioPlayer();
    try {
      return (await player.setFilePath(file.path))?.inMilliseconds.toDouble() ?? 0.0;
    } finally {
      await player.dispose();
    }
  }

  Future<void> _openTimeline() async {
    final video = _baseVideoFile;
    final audio = _audioTrackFile;
    if (video == null || audio == null || _isProcessing || _isImporting) return;
    setState(() => _isImporting = true);
    try {
      final vd = await _trackDuration(video, true);
      final ad = await _trackDuration(audio, false);
      if (!mounted) return;
      if (vd < 200 || ad < 200) throw Exception('مدة أحد المسارين أقصر من 0.2 ثانية.');
      RangeValues valid(RangeValues? range, double max) {
        if (range == null || range.start < 0 || range.end > max || range.end - range.start < 200) {
          return RangeValues(0, max);
        }
        return range;
      }
      var vr = valid(_videoRange, vd);
      var ar = valid(_audioRange, ad);
      final common = vd > ad ? vd : ad;
      final undo = <(RangeValues, RangeValues)>[];
      final redo = <(RangeValues, RangeValues)>[];
      (RangeValues, RangeValues)? gestureStart;
      void remember((RangeValues, RangeValues) old) {
        if (old.$1 == vr && old.$2 == ar) return;
        undo.add(old);
        redo.clear();
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
          Widget track(String label, double duration, RangeValues range, bool isVideo, Color color) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(_rangeLabel(range)),
              Directionality(
                textDirection: TextDirection.ltr,
                child: LayoutBuilder(builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return SizedBox(height: 32, child: Stack(children: [
                    Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(color: Colors.black12, borderRadius: BorderRadius.circular(6)))),
                    Positioned(left: 0, width: width * duration / common, top: 0, bottom: 0,
                      child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(6)))),
                    Positioned(left: width * range.start / common, width: width * (range.end - range.start) / common, top: 3, bottom: 3,
                      child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)))),
                  ]));
                }),
              ),
              Directionality(textDirection: TextDirection.ltr, child: RangeSlider(
                min: 0, max: duration, values: range, activeColor: color,
                onChangeStart: (_) => gestureStart = (vr, ar),
                onChanged: (next) {
                  if (next.end - next.start < 200) return;
                  refresh(() { if (isVideo) { vr = next; } else { ar = next; } });
                },
                onChangeEnd: (_) => refresh(() {
                  final old = gestureStart;
                  if (old != null) remember(old);
                  gestureStart = null;
                }),
              )),
              TextButton.icon(icon: const Icon(Icons.timer_outlined), label: const Text('ضبط رقمي دقيق'), onPressed: () async {
                final next = await editTimeRange(ctx, isVideo ? vr : ar, duration);
                if (!ctx.mounted || next == null || next.end - next.start < 200 || next.start < 0 || next.end > duration) return;
                refresh(() {
                  final old = (vr, ar);
                  if (isVideo) { vr = next; } else { ar = next; }
                  remember(old);
                });
              }),
            ]);
          }
          return AlertDialog(
            title: const Text('المحرر الزمني'),
            content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('المساران على مقياس زمني مشترك. حدّد الجزء المستخدم من كل ملف؛ يبدأ الدمج من بداية الجزأين المختارين.'),
                Directionality(textDirection: TextDirection.ltr, child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('0:00'),
                  Text(_rangeLabel(RangeValues(0, common)).split(' — ').last),
                ])),
                const SizedBox(height: 8),
                track('الفيديو', vd, vr, true, Colors.blue.shade600),
                const Divider(),
                track('الصوت', ad, ar, false, Colors.teal.shade600),
                Wrap(alignment: WrapAlignment.center, children: [
                  IconButton(tooltip: 'تراجع', icon: const Icon(Icons.undo), onPressed: undo.isEmpty ? null : () => refresh(() {
                    redo.add((vr, ar));
                    final previous = undo.removeLast(); vr = previous.$1; ar = previous.$2;
                  })),
                  IconButton(tooltip: 'إعادة', icon: const Icon(Icons.redo), onPressed: redo.isEmpty ? null : () => refresh(() {
                    undo.add((vr, ar));
                    final next = redo.removeLast(); vr = next.$1; ar = next.$2;
                  })),
                  TextButton(onPressed: () => refresh(() {
                    final old = (vr, ar);
                    vr = RangeValues(0, vd); ar = RangeValues(0, ad); remember(old);
                  }), child: const Text('إعادة ضبط')),
                ]),
              ],
            ))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعتماد التوقيت')),
            ],
          );
        }),
      );
      if (mounted && accepted == true) {
        _projectChange(() {
          _videoRange = vr.start == 0 && vr.end == vd ? null : vr;
          _audioRange = ar.start == 0 && ar.end == ad ? null : ar;
        });
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر فتح المحرر الزمني: $e')));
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

  Future<void> _prepareProfessionalMerge() async {
    if (_isProcessing || _isImporting || _baseVideoFile == null || _audioTrackFile == null) return;
    setState(() {
      _isProcessing = true;
      _statusMessage = 'جاري تجهيز المسارات للتصدير الاحترافي…';
      _isError = false;
    });
    File? prepared;
    try {
      prepared = await _mergeCurrent();
      if (!mounted) return;
      await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
        ProfessionalExportScreen(source: prepared!, video: true)));
      if (mounted) setState(() => _statusMessage = '');
    } catch (e) {
      if (mounted) setState(() { _statusMessage = 'تعذر تجهيز المسارات: $e'; _isError = true; });
    } finally {
      if (prepared != null) { try { await prepared.delete(); } catch (_) {} }
      if (mounted) setState(() => _isProcessing = false);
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
          PopupMenuButton<String>(
            tooltip: 'إدارة المشروع',
            enabled: !_projectLoading && !_isImporting && !_isProcessing,
            icon: const Icon(Icons.folder_outlined),
            onSelected: (action) {
              if (action == 'new') { unawaited(_newProject()); }
              if (action == 'save') { unawaited(_saveNamedProject()); }
              if (action == 'open') { unawaited(_openSavedProjects()); }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'new', child: Text('مشروع جديد')),
              PopupMenuItem(value: 'save', child: Text('حفظ نسخة باسم')),
              PopupMenuItem(value: 'open', child: Text('فتح مشروع محفوظ')),
            ],
          ),
          IconButton(
            tooltip: 'تغيير وجهة الحفظ',
            onPressed: () => ExportDestinationService.chooseDestination(context),
            icon: const Icon(Icons.drive_file_move_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: _projectLoading ? const Center(child: CircularProgressIndicator()) : SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  const Icon(Icons.save_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_draftStatus, style: Theme.of(context).textTheme.bodySmall)),
                  if (_draftDirty) IconButton(
                    tooltip: 'إعادة محاولة الحفظ',
                    icon: const Icon(Icons.sync),
                    onPressed: () => unawaited(_flushDraft()),
                  ),
                ]),
              ),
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
                                    _projectChange(() {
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
                    FilledButton.icon(
                      onPressed: (_isProcessing || _isImporting || _baseVideoFile == null || _audioTrackFile == null) ? null : _openTimeline,
                      icon: const Icon(Icons.view_timeline_outlined),
                      label: const Text('المحرر الزمني للفيديو والصوت'),
                    ),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _baseVideoFile == null) ? null : () => _editMergeRange(true), icon: const Icon(Icons.timer), label: Text('توقيت الفيديو: ${_rangeLabel(_videoRange)}')),
                    OutlinedButton.icon(onPressed: (_isProcessing || _isImporting || _audioTrackFile == null) ? null : () => _editMergeRange(false), icon: const Icon(Icons.timer), label: Text('توقيت الصوت: ${_rangeLabel(_audioRange)}')),
                    TextButton(onPressed: (_isProcessing || _isImporting) ? null : () => _projectChange(() { _videoRange = null; _audioRange = null; }), child: const Text('استخدام الملفات كاملة')),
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
                            : (v) => _projectChange(() => _audioVolume = v),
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
                                _projectChange(() => _keepOriginalVideoAudio = val),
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
                              : (v) => _projectChange(() => _originalVideoVolume = v),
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
                      OutlinedButton.icon(
                        onPressed: _isProcessing || _isImporting ? null : _prepareProfessionalMerge,
                        icon: const Icon(Icons.tune_rounded),
                        label: const Text('تصدير احترافي للدمج'),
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
                      onChanged: (_) => _scheduleDraft(),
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
                  onPressed: _isProcessing ? null : () => Navigator.push<void>(
                    context, MaterialPageRoute(builder: (_) =>
                      ProfessionalExportScreen(source: _exportedFile!, video: true))),
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('تصدير احترافي للنتيجة'),
                ),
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

