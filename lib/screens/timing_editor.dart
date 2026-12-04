import 'dart:async';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:file_picker/file_picker.dart';
import '../services/transcription_service.dart';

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
  @override
  void initState() {
    super.initState();
    if (widget.audioPath != null) unawaited(_loadAudio(widget.audioPath!));
  }
  Future<void> _loadAudio(String path) async {
    if (_loadingAudio || !mounted) return;
    setState(() { _loadingAudio = true; _ready = false; _audioError = null; });
    try {
      await _player.stop();
      await _player.setFilePath(path);
      if (mounted) setState(() => _ready = true);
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
  void dispose() { unawaited(_player.dispose()); super.dispose(); }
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
        Slider(value: ms.toDouble(), max: total > 0 ? total.toDouble() : 1.0,
          onChanged: total > 0 ? (value) => _seek(value.round()) : null),
        Text('${TranscriptionResult.timestamp(ms,true)} / ${TranscriptionResult.timestamp(total,true)}', textDirection: TextDirection.ltr),
      ],
    ]);
  }
  void error() => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('التوقيت غير صالح أو يسبق الصفر أو ترتيب المقاطع.')));
  void shift(int ms) {
    try { final next = result.shift(ms); setState(() => result = next); }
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
    appBar: AppBar(title:const Text('تحرير التوقيتات'),actions:[TextButton(onPressed:()=>Navigator.pop(context,result),child:const Text('اعتماد',style:TextStyle(color:Colors.white)))]),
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
              trailing:const Icon(Icons.edit),onTap:()=>edit(i));
          })),
        ]);
      },
    )),
  );
}
