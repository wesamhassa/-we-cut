import 'dart:async';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:file_picker/file_picker.dart';
import '../services/transcription_service.dart';
import '../services/waveform_service.dart';

class TimingEditor extends StatefulWidget {
  const TimingEditor({super.key, required this.result, this.audioPath});
  final TranscriptionResult result;
  final String? audioPath;
  @override
  State<TimingEditor> createState() => _TimingEditorState();
}
class _TimingEditorState extends State<TimingEditor> {
  late TranscriptionResult result = widget.result;
  final _player = AudioPlayer();
  bool _loadingAudio = false;
  bool _ready = false;
  String? _audioError;
  List<double> _peaks = const [];
  bool _waveLoading = false;
  int _waveGeneration = 0;
  TranscriptSegment? _loop;
  bool _loopSeeking = false;
  StreamSubscription<Duration>? _loopSub;
  Future<void> _loadWave(String path, Duration duration) async {
    final generation = ++_waveGeneration;
    if (mounted) setState(() { _waveLoading = true; _peaks = const []; });
    try {
      final values = await WaveformService.extract(path, duration);
      if (mounted && generation == _waveGeneration) setState(() => _peaks = values);
    } catch (_) {
      // Audio playback remains available if FFmpeg cannot extract a waveform.
    } finally {
      if (mounted && generation == _waveGeneration) setState(() => _waveLoading = false);
    }
  }
  Future<void> _repeat(TranscriptSegment cue) async {
    final duration = _player.duration?.inMilliseconds ?? 0;
    if (!_ready || cue.startMs >= duration || cue.endMs > duration) { error(); return; }
    setState(() => _loop = cue);
    await _seek(cue.startMs);
    if (mounted && !_player.playing) await _toggle();
  }
  void _clearLoop() { if (_loop != null && mounted) setState(() => _loop = null); }

  @override
  void initState() {
    super.initState();
    _loopSub = _player.positionStream.listen((position) async {
      final cue = _loop;
      if (cue == null || !_player.playing || _loopSeeking || !mounted) return;
      if (position.inMilliseconds >= cue.endMs) {
        _loopSeeking = true;
        try { await _seek(cue.startMs); } finally { _loopSeeking = false; }
      }
    });
    if (widget.audioPath != null) unawaited(_loadAudio(widget.audioPath!));
  }
  Future<void> _loadAudio(String path) async {
    if (_loadingAudio || !mounted) return;
    ++_waveGeneration;
    setState(() { _loadingAudio = true; _ready = false; _audioError = null; _loop = null; _peaks = const []; _waveLoading = false; });
    try {
      await _player.stop();
      await _player.setFilePath(path);
      if (mounted) {
        setState(() => _ready = true);
        final duration = _player.duration;
        if (duration != null) unawaited(_loadWave(path, duration));
      }
    } catch (_) {
      if (mounted) setState(() => _audioError = 'تعذر تشغيل التسجيل. اختر ملفاً صوتياً مدعوماً.');
    } finally {
      if (mounted) setState(() => _loadingAudio = false);
    }
  }
  Future<void> _pickAudio() async {
    if (_loadingAudio) return;
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.audio, allowMultiple: false);
      if (!mounted || picked == null || picked.files.single.path == null) return;
      await _loadAudio(picked.files.single.path!);
    } catch (_) {
      if (mounted) setState(() => _audioError = 'تعذر اختيار التسجيل.');
    }
  }
  Future<void> _seek(int ms) async {
    if (!_ready) return;
    final end = _player.duration?.inMilliseconds ?? 0;
    if (end <= 0) return;
    try {
      await _player.seek(Duration(milliseconds: ms.clamp(0, end).toInt()));
    } catch (_) {
      if (mounted) setState(() => _audioError = 'تعذر الانتقال إلى التوقيت.');
    }
  }
  Future<void> _toggle() async {
    if (!_ready) return;
    try {
      if (_player.playing && _player.processingState != ProcessingState.completed) {
        await _player.pause();
      } else {
        if (_player.processingState == ProcessingState.completed) await _player.seek(Duration.zero);
        unawaited(_player.play().catchError((Object _) {
          if (mounted) setState(() => _audioError = 'تعذر تشغيل الصوت');
        }));
      }
    } catch (_) {
      if (mounted) setState(() => _audioError = 'تعذر تشغيل الصوت');
    }
  }
  @override
  void dispose() { ++_waveGeneration; _loopSub?.cancel(); unawaited(_player.dispose()); super.dispose(); }
  Widget _transport(Duration position) {
    final total = _player.duration?.inMilliseconds ?? 0;
    final ms = position.inMilliseconds.clamp(0, total).toInt();
    return Column(children: [
      OutlinedButton.icon(onPressed: _loadingAudio ? null : _pickAudio,
        icon: const Icon(Icons.audio_file), label: const Text('اختيار تسجيل للمعاينة')),
      if (_loadingAudio) const LinearProgressIndicator(),
      if (_audioError != null) Text(_audioError!),
      if (_ready) ...[
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(tooltip: 'رجوع خمس ثوانٍ', onPressed: () => _seek(ms - 5000), icon: const Icon(Icons.fast_rewind)),
          StreamBuilder<PlayerState>(stream: _player.playerStateStream, initialData: _player.playerState,
            builder: (context, state) => IconButton(tooltip: 'تشغيل أو إيقاف', onPressed: _toggle, icon: Icon(state.data?.playing == true && state.data?.processingState != ProcessingState.completed ? Icons.pause_circle : Icons.play_circle))),
          IconButton(tooltip: 'تقديم خمس ثوانٍ', onPressed: () => _seek(ms + 5000), icon: const Icon(Icons.fast_forward)),
        ]),
        if (_waveLoading) const Text('جاري استخراج الموجة الصوتية...'),
        if (_peaks.isNotEmpty) LayoutBuilder(builder: (context, constraints) =>
          GestureDetector(onTapDown: (details) {
            _clearLoop();
            if (constraints.maxWidth > 0) _seek((details.localPosition.dx / constraints.maxWidth * total).round());
          }, child: SizedBox(width: double.infinity, height: 48,
            child: CustomPaint(painter: _WavePainter(_peaks, total > 0 ? ms / total : 0)))),
        if (!_waveLoading && _peaks.isEmpty) const Text('الموجة غير متاحة لهذا التسجيل', style:TextStyle(fontSize:11)),
        if (_loop != null) TextButton.icon(onPressed:_clearLoop,icon:const Icon(Icons.repeat),label:const Text('إيقاف تكرار الجملة')),
        Slider(value: ms.toDouble(), max: total > 0 ? total.toDouble() : 1.0,
          onChanged: total > 0 ? (value) { _clearLoop(); _seek(value.round()); } : null),
        Text('${TranscriptionResult.timestamp(ms,true)} / ${TranscriptionResult.timestamp(total,true)}', textDirection: TextDirection.ltr),
      ],
    ]);
  }
  final _undo = <TranscriptionResult>[];
  final _redo = <TranscriptionResult>[];
  void _apply(TranscriptionResult next) {
    _clearLoop();
    setState(() {
      _undo.add(result);
      if (_undo.length > 30) _undo.removeAt(0);
      _redo.clear();
      result = next;
    });
  }
  void _undoEdit() {
    _clearLoop();
    if (_undo.isEmpty) return;
    setState(() { _redo.add(result); result = _undo.removeLast(); });
  }
  void _redoEdit() {
    _clearLoop();
    if (_redo.isEmpty) return;
    setState(() { _undo.add(result); result = _redo.removeLast(); });
  }
  Future<void> _split(int i) async {
    final cue = result.segments[i];
    final words = cue.text.trim().split(RegExp(r'\s+'));
    if (words.length < 2 || cue.endMs - cue.startMs < 2) { error(); return; }
    var word = words.length ~/ 2;
    var seconds = ((cue.startMs + cue.endMs) / 2000).toStringAsFixed(3);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('تقسيم الجملة'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(initialValue: seconds, keyboardType: const TextInputType.numberWithOptions(decimal:true), decoration: const InputDecoration(labelText:'لحظة الفصل بالثواني'), onChanged:(v)=>seconds=v),
          DropdownButton<int>(isExpanded:true, value:word, items: List.generate(words.length-1,(n)=>DropdownMenuItem(value:n+1,child:Text('بعد: ' + words[n],overflow:TextOverflow.ellipsis))), onChanged:(v){if(v!=null)update(()=>word=v);}),
          Text(words.take(word).join(' ')),
          const Divider(),
          Text(words.skip(word).join(' ')),
        ])),
        actions: [TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تقسيم'))],
      ),
    ));
    if (!mounted || ok != true) return;
    try {
      final time = double.parse(seconds);
      if (!time.isFinite || time < 0 || time > 86400) throw const FormatException('time');
      _apply(result.splitSegment(i,(time*1000).round(),word));
    } on FormatException { error(); }
  }
  void _merge(int i) {
    try { _apply(result.mergeNext(i)); } on FormatException { error(); }
  }
  void error() => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('التوقيت غير صالح أو يسبق الصفر أو ترتيب المقاطع.')));
  void shift(int ms) {
    try { final next = result.shift(ms); _apply(next); }
    on FormatException { error(); }
  }
  Future<void> edit(int i) async {
    final cue = result.segments[i];
    String start = (cue.startMs / 1000).toStringAsFixed(3);
    String end = (cue.endMs / 1000).toStringAsFixed(3);
    String text = cue.text;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('المقطع ${i + 1}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(initialValue:start, keyboardType:const TextInputType.numberWithOptions(decimal:true), decoration:const InputDecoration(labelText:'البداية بالثواني'), onChanged:(v)=>start=v),
        TextFormField(initialValue:end, keyboardType:const TextInputType.numberWithOptions(decimal:true), decoration:const InputDecoration(labelText:'النهاية بالثواني'), onChanged:(v)=>end=v),
        TextFormField(initialValue:text, maxLines:4, decoration:const InputDecoration(labelText:'النص'), onChanged:(v)=>text=v),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حفظ'))],
    ));
    if (ok != true || !mounted) return;
    try {
      final a=double.parse(start), b=double.parse(end);
      if(!a.isFinite || !b.isFinite || a<0 || b>86400 || b<=a) throw const FormatException('time');
      final items=result.segments.toList();
      items[i]=TranscriptSegment((a*1000).round(),(b*1000).round(),text.trim());
      final next=result.withSegments(items);
      setState(()=>result=next);
    } on FormatException { error(); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title:const Text('تحرير التوقيتات'),actions:[IconButton(tooltip:'تراجع',onPressed:_undo.isEmpty?null:_undoEdit,icon:const Icon(Icons.undo)),IconButton(tooltip:'إعادة',onPressed:_redo.isEmpty?null:_redoEdit,icon:const Icon(Icons.redo)),TextButton(onPressed:()=>Navigator.pop(context,result),child:const Text('اعتماد',style:TextStyle(color:Colors.white)))]),
    body: SafeArea(child: StreamBuilder<Duration>(
      stream: _player.positionStream, initialData: Duration.zero,
      builder: (context, snapshot) {
        final position = snapshot.data ?? Duration.zero;
        final active = _ready ? result.activeSegmentAt(position.inMilliseconds) : -1;
        return Column(children:[
          _transport(position),
          if (active >= 0) Padding(padding: const EdgeInsets.all(8), child: Text(result.segments[active].text, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold))),
          Wrap(spacing:8,children:[
            OutlinedButton(onPressed:()=>shift(-500),child:const Text('تقديم 0.5 ثانية')),
            OutlinedButton(onPressed:()=>shift(500),child:const Text('تأخير 0.5 ثانية')),
          ]),
          const Text('اضغط على الجملة لتحريرها أو زر الانتقال لمراجعة توقيتها.'),
          Expanded(child:ListView.builder(itemCount:result.segments.length,itemBuilder:(context,i){
            final cue=result.segments[i];
            return ListTile(selected: i == active, selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
              title:Text(cue.text),subtitle:Text('${TranscriptionResult.timestamp(cue.startMs,true)} — ${TranscriptionResult.timestamp(cue.endMs,true)}',textDirection:TextDirection.ltr),
              leading: IconButton(tooltip: 'الانتقال إلى بداية الجملة', onPressed: _ready ? () => _seek(cue.startMs) : null, icon: const Icon(Icons.play_arrow)),
              trailing: PopupMenuButton<String>(onSelected:(action){
                if(action=='edit') edit(i);
                if(action=='split') _split(i);
                if(action=='merge') _merge(i);
                if(action=='repeat') _repeat(cue);
              },itemBuilder:(_)=>[
                PopupMenuItem(value:'repeat',enabled:_ready,child:const Text('تكرار الجملة')),
                const PopupMenuItem(value:'edit',child:Text('تعديل')),
                const PopupMenuItem(value:'split',child:Text('تقسيم الجملة')),
                PopupMenuItem(value:'merge',enabled:i+1<result.segments.length,child:const Text('دمج مع التالية')),
              ]),onTap:()=>edit(i));
          })),
        ]);
      },
    )),
  );
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.peaks, this.progress);
  final List<double> peaks;
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final step = size.width / peaks.length;
    final paint = Paint()..strokeWidth = (step * .65).clamp(.5, 4).toDouble()..strokeCap = StrokeCap.round;
    for (var i = 0; i < peaks.length; i++) {
      final x = (i + .5) * step;
      final h = (peaks[i] * size.height / 2).clamp(1.0, size.height / 2).toDouble();
      paint.color = i / peaks.length <= progress ? const Color(0xFF285E83) : const Color(0xFF93C5E4);
      canvas.drawLine(Offset(x,size.height/2-h),Offset(x,size.height/2+h),paint);
    }
    paint..color=const Color(0xFFC6A15B)..strokeWidth=2;
    final x = size.width * progress.clamp(0,1);
    canvas.drawLine(Offset(x,0),Offset(x,size.height),paint);
  }
  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) => oldDelegate.peaks != peaks || oldDelegate.progress != progress;
}
