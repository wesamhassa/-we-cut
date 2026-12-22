import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';

import '../services/pro_export_service.dart';
import '../services/timeline_preview_plan.dart';
import 'time_range_dialog.dart';

class TimelineEditResult {
  const TimelineEditResult(this.plan, this.videoDurationMs, this.audioDurationMs);
  final TimelinePreviewPlan plan;
  final int videoDurationMs, audioDurationMs;
}

/// A local, non-rendering preview. Video is the transport master; audio is
/// positioned against its independent trim start and corrected for drift.
class TimelineEditorScreen extends StatefulWidget {
  const TimelineEditorScreen({super.key, required this.video, required this.audio,
    required this.initialVideo, required this.initialAudio, required this.audioGain,
    required this.keepOriginal, required this.originalGain});
  final File video, audio;
  final RangeValues? initialVideo, initialAudio;
  final double audioGain, originalGain;
  final bool keepOriginal;

  @override
  State<TimelineEditorScreen> createState() => _TimelineEditorScreenState();
}

class _TimelineEditorScreenState extends State<TimelineEditorScreen>
    with WidgetsBindingObserver {
  late final VideoPlayerController _video;
  final AudioPlayer _audio = AudioPlayer();
  TimelinePreviewPlan? _plan;
  final _undo = <TimelinePreviewPlan>[], _redo = <TimelinePreviewPlan>[];
  TimelinePreviewPlan? _gesture;
  final _markers = <int>[];
  Timer? _timer;
  Future<void>? _tickTask, _scrubPause;
  bool _scrubResume = false;
  int _videoMs = 0, _audioMs = 0, _position = 0;
  bool _ready = false, _busy = false, _playing = false, _loop = false;
  bool _originalOnly = false, _hasOriginalAudio = false, _foreground = true;
  bool _disposing = false, _scrubbing = false;
  String _error = '';

  bool get _active => mounted && !_disposing;
  TimelinePreviewPlan get _current => _plan!;
  bool get _canTrim => _ready && !_busy && !_playing && !_scrubbing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _video = VideoPlayerController.file(widget.video,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _video.initialize();
      if (!_active) return;
      final duration = await _audio.setFilePath(widget.audio.path);
      if (!_active) return;
      _videoMs = _video.value.duration.inMilliseconds;
      _audioMs = duration?.inMilliseconds ?? 0;
      try {
        _hasOriginalAudio = (await ProExportMedia.probe(widget.video)).hasAudio;
      } catch (_) {
        // A playable source can still lack readable container metadata.
        _hasOriginalAudio = true;
      }
      if (!_active) return;
      _plan = TimelinePreviewPlan(
        video: TimelineClip.validated(_videoMs, widget.initialVideo?.start.round(), widget.initialVideo?.end.round()),
        audio: TimelineClip.validated(_audioMs, widget.initialAudio?.start.round(), widget.initialAudio?.end.round()),
        audioGain: widget.audioGain, keepOriginal: widget.keepOriginal, originalGain: widget.originalGain,
      );
      await _applyGains();
      if (!_active) return;
      await _seekNative(0);
      if (!_active) return;
      setState(() => _ready = true);
      _timer = Timer.periodic(const Duration(milliseconds: 120), (_) => _scheduleTick());
    } catch (e) {
      if (_active) setState(() => _error = 'تعذر فتح المعاينة المباشرة: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _ready && _active) {
      setState(() => _playing = false);
      unawaited(_pauseNative().catchError((Object _) {}));
    }
  }

  @override
  void dispose() {
    _disposing = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    try { await _audio.dispose(); } catch (_) {}
    try { await _video.dispose(); } catch (_) {}
  }

  Future<void> _pauseNative() async {
    await Future.wait([_video.pause(), _audio.pause()]);
  }

  Future<void> _seekNative(int projectMs) async {
    final pos = _current.clamp(projectMs);
    await Future.wait([
      _video.seekTo(Duration(milliseconds: _current.videoAt(pos))),
      _audio.seek(Duration(milliseconds: _current.audioAt(pos))),
    ]);
    if (_active) setState(() => _position = pos);
  }

  Future<void> _applyGains() async {
    final gains = _current.previewGains(
      hasOriginalAudio: _hasOriginalAudio, originalOnly: _originalOnly);
    await Future.wait([_video.setVolume(gains.$1), _audio.setVolume(gains.$2)]);
  }

  void _playAudio() {
    unawaited(_audio.play().catchError((Object error) {
      if (!_active) return;
      setState(() { _playing = false; _error = 'تعذر تشغيل المسار الصوتي: $error'; });
      unawaited(_video.pause().catchError((Object _) {}));
    }));
  }

  Future<void> _startPlayback(int position) async {
    if (!_active || !_foreground) return;
    await _seekNative(position >= _current.durationMs ? 0 : position);
    if (!_active || !_foreground) return;
    await _applyGains();
    if (!_active || !_foreground) return;
    await _video.play();
    if (!_active || !_foreground) { await _pauseNative(); return; }
    setState(() => _playing = true);
    _playAudio();
  }

  void _scheduleTick() {
    if (!_active || !_playing || _busy || _scrubbing || _tickTask != null) return;
    final task = _tick();
    _tickTask = task;
    unawaited(task.whenComplete(() {
      if (_tickTask == task) _tickTask = null;
    }));
  }

  Future<void> _tick() async {
    try {
      final value = _video.value;
      if (value.hasError) throw Exception(value.errorDescription);
      final pos = _current.projectAtVideo(value.position.inMilliseconds);
      if (pos >= _current.durationMs || value.isCompleted) {
        await _pauseNative();
        if (!_active || !_playing) return;
        if (_loop && _foreground) {
          await _startPlayback(0);
        } else {
          await _seekNative(_current.durationMs);
          if (_active) setState(() => _playing = false);
        }
        return;
      }
      if (!_active || !_playing) return;
      setState(() => _position = pos);
      if (value.isBuffering) {
        if (_audio.playing) await _audio.pause();
        return;
      }
      if (!value.isPlaying) {
        // Interruption: stop both rather than unexpectedly restarting.
        await _pauseNative();
        if (_active) setState(() => _playing = false);
        return;
      }
      if (!_audio.playing || _audio.processingState == ProcessingState.completed ||
          _current.correctAudio(pos, _audio.position.inMilliseconds)) {
        await _audio.seek(Duration(milliseconds: _current.audioAt(pos)));
        if (_active && _playing && _foreground && !_busy && !_audio.playing) _playAudio();
      }
    } catch (e) {
      try { await _pauseNative(); } catch (_) {}
      if (_active) setState(() { _playing = false; _error = 'تعذرت مزامنة المعاينة: $e'; });
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (!_active || !_ready || _busy) return;
    setState(() { _busy = true; _error = ''; });
    try {
      await _tickTask;
      if (!_active) return;
      await action();
    } catch (e) {
      try { await _pauseNative(); } catch (_) {}
      if (_active) setState(() { _playing = false; _error = 'تعذرت المعاينة: $e'; });
    } finally {
      if (_active) setState(() => _busy = false);
    }
  }

  Future<void> _seek(int pos) => _perform(() async {
    final resume = _playing;
    _playing = false;
    await _pauseNative();
    if (!_active) return;
    if (resume && pos < _current.durationMs && _foreground) {
      await _startPlayback(pos);
    } else {
      await _seekNative(pos);
    }
  });

  void _beginScrub() {
    if (_busy || _scrubbing) return;
    _scrubResume = _playing;
    setState(() { _scrubbing = true; _playing = false; });
    _scrubPause = () async {
      try { await _tickTask; if (_active) await _pauseNative(); } catch (_) {}
    }();
  }

  void _finishScrub(double value) {
    final resume = _scrubResume;
    final paused = _scrubPause;
    _scrubResume = false;
    _scrubPause = null;
    setState(() => _scrubbing = false);
    unawaited(_perform(() async {
      await paused;
      if (!_active) return;
      final pos = _current.clamp(value.round());
      if (resume && pos < _current.durationMs && _foreground) {
        await _startPlayback(pos);
      } else {
        await _seekNative(pos);
      }
    }));
  }

  void _togglePlayback() => unawaited(_perform(() async {
    if (_playing) {
      _playing = false;
      await _pauseNative();
      if (_active) setState(() {});
    } else {
      await _startPlayback(_position);
    }
  }));

  void _remember(TimelinePreviewPlan previous) {
    if (previous == _current) return;
    _undo.add(previous);
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  void _applyEdit(TimelinePreviewPlan next, {bool timeChanged = true}) {
    if (!_active || _busy) return;
    final previous = _current;
    setState(() {
      _plan = next;
      _remember(previous);
      _position = _current.clamp(_position);
      _markers.removeWhere((m) => m > _current.durationMs);
    });
    unawaited(timeChanged ? _seek(_position) : _perform(_applyGains));
  }

  void _undoRedo(bool redo) {
    if (!_canTrim) return;
    final from = redo ? _redo : _undo, to = redo ? _undo : _redo;
    if (from.isEmpty) return;
    setState(() {
      to.add(_current);
      _plan = from.removeLast();
      _position = _current.clamp(_position);
      _markers.removeWhere((m) => m > _current.durationMs);
    });
    unawaited(_perform(() async { await _applyGains(); await _seekNative(_position); }));
  }

  Future<void> _numeric(bool video) async {
    if (!_canTrim) return;
    final clip = video ? _current.video : _current.audio;
    final max = video ? _videoMs : _audioMs;
    final next = await editTimeRange(context,
      RangeValues(clip.startMs.toDouble(), clip.endMs.toDouble()), max.toDouble());
    if (!_active || next == null || next.end - next.start < 200) return;
    final updated = TimelineClip.validated(max, next.start.round(), next.end.round());
    _applyEdit(video ? _current.copyWith(video: updated) : _current.copyWith(audio: updated));
  }

  void _markBoundary(bool video, bool start) {
    if (!_canTrim) return;
    final clip = video ? _current.video : _current.audio;
    final pos = video ? _current.videoAt(_position) : _current.audioAt(_position);
    final next = start ? TimelineClip(pos, clip.endMs) : TimelineClip(clip.startMs, pos);
    if (next.durationMs < 200) return;
    _applyEdit(video ? _current.copyWith(video: next) : _current.copyWith(audio: next));
  }

  String _time(int ms) {
    final d = Duration(milliseconds: ms);
    final h = d.inHours, m = (d.inMinutes % 60).toString().padLeft(2, '0');
    return '${h > 0 ? '$h:' : ''}$m:${(d.inSeconds % 60).toString().padLeft(2, '0')}.${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
  }

  Widget _track(bool video) {
    final clip = video ? _current.video : _current.audio;
    final total = video ? _videoMs : _audioMs;
    final head = video ? _current.videoAt(_position) : _current.audioAt(_position);
    final common = _videoMs > _audioMs ? _videoMs : _audioMs;
    final color = video ? const Color(0xFF4A91C2) : const Color(0xFF168D83);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(video ? Icons.movie_outlined : Icons.graphic_eq, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(video ? 'مسار الفيديو' : 'المسار الصوتي',
          style: const TextStyle(fontWeight: FontWeight.bold))),
        Text(_time(total), style: Theme.of(context).textTheme.bodySmall),
      ]),
      Text('${_time(clip.startMs)} — ${_time(clip.endMs)}', textAlign: TextAlign.center),
      Directionality(textDirection: TextDirection.ltr, child: LayoutBuilder(builder: (_, c) {
        final width = c.maxWidth;
        return SizedBox(height: 30, child: Stack(children: [
          Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)))),
          Positioned(left: 0, width: width * total / common, top: 0, bottom: 0,
            child: DecoratedBox(decoration: BoxDecoration(color: color.withValues(alpha: 0.20), borderRadius: BorderRadius.circular(8)))),
          Positioned(left: width * clip.startMs / common, width: width * clip.durationMs / common,
            top: 3, bottom: 3, child: DecoratedBox(decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(5)))),
          Positioned(left: (width * head / common).clamp(0.0, (width - 2).clamp(0.0, width)).toDouble(),
            top: 0, bottom: 0, width: 2, child: ColoredBox(color: Theme.of(context).colorScheme.onSurface)),
        ]));
      })),
      Directionality(textDirection: TextDirection.ltr, child: RangeSlider(
        min: 0, max: total.toDouble(), activeColor: color,
        values: RangeValues(clip.startMs.toDouble(), clip.endMs.toDouble()),
        onChangeStart: _canTrim ? (_) => _gesture = _current : null,
        onChanged: _canTrim ? (r) {
          if (r.end - r.start < 200) return;
          final next = TimelineClip(r.start.round(), r.end.round());
          setState(() {
            _plan = video ? _current.copyWith(video: next) : _current.copyWith(audio: next);
            _position = _current.clamp(_position);
          });
        } : null,
        onChangeEnd: _canTrim ? (_) {
          setState(() {
            if (_gesture != null) _remember(_gesture!);
            _gesture = null;
            _markers.removeWhere((m) => m > _current.durationMs);
          });
          unawaited(_seek(_position));
        } : null,
      )),
      Wrap(alignment: WrapAlignment.center, children: [
        TextButton(onPressed: !_canTrim ? null : () => _numeric(video), child: const Text('توقيت رقمي')),
        TextButton(onPressed: !_canTrim ? null : () => _markBoundary(video, true), child: const Text('ابدأ من المؤشر')),
        TextButton(onPressed: !_canTrim ? null : () => _markBoundary(video, false), child: const Text('انتهِ عند المؤشر')),
      ]),
    ]);
  }

  Widget _mixSlider(bool original) {
    final value = original ? _current.originalGain : _current.audioGain;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${original ? 'صوت الفيديو' : 'الصوت المضاف'}: ${(value * 100).round()}%'),
      Slider(value: value, min: 0, max: original ? 1 : 2,
        onChangeStart: _busy ? null : (_) => _gesture = _current,
        onChanged: _busy ? null : (v) => setState(() => _plan = original
          ? _current.copyWith(originalGain: v) : _current.copyWith(audioGain: v)),
        onChangeEnd: _busy ? null : (_) {
          setState(() { if (_gesture != null) _remember(_gesture!); _gesture = null; });
          unawaited(_perform(_applyGains));
        }),
    ]);
  }

  Future<void> _commit() async {
    if (!_ready || _busy || _scrubbing) return;
    await _perform(() async {
      _playing = false;
      await _pauseNative();
    });
    if (_active && _error.isEmpty) {
      Navigator.pop(context, TimelineEditResult(_current, _videoMs, _audioMs));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('المحرر الزمني المباشر'), actions: [
          TextButton(onPressed: !_ready || _busy || _scrubbing ? null : _commit,
            child: const Text('اعتماد', style: TextStyle(color: Colors.white))),
        ]),
        body: SafeArea(child: !_ready
          ? Center(child: _error.isEmpty ? const CircularProgressIndicator() :
              Padding(padding: const EdgeInsets.all(16), child: Text(_error)))
          : ListView(padding: const EdgeInsets.all(12), children: [
            Container(height: 230, color: Colors.black, alignment: Alignment.center,
              child: AspectRatio(aspectRatio: _video.value.aspectRatio, child: VideoPlayer(_video))),
            const SizedBox(height: 8),
            Directionality(textDirection: TextDirection.ltr, child: Slider(
              value: _position.clamp(0, _current.durationMs).toDouble(),
              max: _current.durationMs.toDouble(),
              onChangeStart: _busy ? null : (_) => _beginScrub(),
              onChanged: _busy ? null : (v) => setState(() => _position = v.round()),
              onChangeEnd: _busy ? null : _finishScrub,
            )),
            Text('${_time(_position)} / ${_time(_current.durationMs)}', textAlign: TextAlign.center),
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              IconButton(tooltip: 'رجوع 5 ثوان', onPressed: _busy ? null : () => _seek(_position - 5000),
                icon: const Icon(Icons.replay_5)),
              FilledButton.tonalIcon(onPressed: _busy ? null : _togglePlayback,
                icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                label: Text(_playing ? 'إيقاف مؤقت' : 'تشغيل')),
              IconButton(tooltip: 'تقدم 5 ثوان', onPressed: _busy ? null : () => _seek(_position + 5000),
                icon: const Icon(Icons.forward_5)),
              IconButton(tooltip: _loop ? 'إيقاف التكرار' : 'تكرار الجزء',
                onPressed: _busy ? null : () => setState(() => _loop = !_loop),
                icon: Icon(Icons.repeat, color: _loop ? Theme.of(context).colorScheme.primary : null)),
              IconButton(tooltip: 'إضافة علامة زمنية', onPressed: _busy || _markers.length >= 30 ? null : () {
                setState(() {
                  if (!_markers.contains(_position)) { _markers.add(_position); _markers.sort(); }
                });
              }, icon: const Icon(Icons.bookmark_add_outlined)),
            ]),
            if (_markers.isNotEmpty) Wrap(spacing: 6, children: [
              for (final marker in _markers) InputChip(label: Text(_time(marker)),
                onPressed: _busy ? null : () => _seek(marker),
                onDeleted: _busy ? null : () => setState(() => _markers.remove(marker))),
            ]),
            if (_error.isNotEmpty) Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const Divider(),
            Row(children: [
              const Expanded(child: Text('حدود المقاطع', style: TextStyle(fontWeight: FontWeight.bold))),
              IconButton(tooltip: 'تراجع', onPressed: !_canTrim || _undo.isEmpty ? null : () => _undoRedo(false),
                icon: const Icon(Icons.undo)),
              IconButton(tooltip: 'إعادة', onPressed: !_canTrim || _redo.isEmpty ? null : () => _undoRedo(true),
                icon: const Icon(Icons.redo)),
            ]),
            _track(true), const Divider(), _track(false), const Divider(),
            SwitchListTile(contentPadding: EdgeInsets.zero,
              title: const Text('إبقاء الصوت الأصلي'), value: _current.keepOriginal && _hasOriginalAudio,
              onChanged: _busy || !_hasOriginalAudio ? null : (v) => _applyEdit(_current.copyWith(keepOriginal: v), timeChanged:false)),
            _mixSlider(false),
            if (_current.keepOriginal && _hasOriginalAudio) _mixSlider(true),
            OutlinedButton.icon(onPressed: !_hasOriginalAudio || _busy ? null : () {
              setState(() => _originalOnly = !_originalOnly);
              unawaited(_perform(_applyGains));
            }, icon: const Icon(Icons.compare_arrows),
              label: Text(_originalOnly ? 'الاستماع إلى المزيج' : 'مقارنة: الصوت الأصلي فقط')),
            const SizedBox(height: 8),
            const Text('تبدأ المعاينة من بداية كل جزء محدد وتنتهي عند الأقصر. العلامات للتنقل داخل هذه الجلسة. المزامنة والمستويات تقريبية؛ افحص معاينة الدمج للتأكد من الناتج النهائي.',
              style: TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
          ])),
      ));
  }
}
