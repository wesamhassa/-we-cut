import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:just_audio/just_audio.dart';

class _Layer {
  _Layer(this.path);
  final String path;
  double x = .1, y = .1, size = .65, opacity = 1, angle = 0;
  bool fill = false;
}
class _Track {
  _Track(this.path);
  final String path;
  double volume = 1, start = 0, end = 0, delay = 0;
}
class DesignAudioScreen extends StatefulWidget {
  const DesignAudioScreen({super.key});
  @override
  State<DesignAudioScreen> createState() => _DesignAudioScreenState();
}
class _DesignAudioScreenState extends State<DesignAudioScreen> with WidgetsBindingObserver {
  final _canvas = GlobalKey();
  final _layers = <_Layer>[];
  final _tracks = <_Track>[];
  final _player = AudioPlayer();
  final _caption = TextEditingController();
  _Layer? _selected;
  double _ratio = 1;
  Color _background = Colors.white, _textColor = Colors.white;
  double _textSize = 22;
  bool _bold = true;
  bool _busy = false, _mix = true;
  File? _result;
  String _message = '';
  bool _restoring = true;
  Timer? _saveTimer;
  Future<void> _saveQueue = Future<void>.value();
  String? _lastSnapshot;
  String _saveStatus = 'استعادة المسودة…';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreDraft();
  }
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (!_restoring) {
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(milliseconds: 600), _flushDraft);
    }
  }
  Future<Directory> _draftDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/WE_CUT/design_draft').create(recursive: true);
  }
  String _snapshot() => jsonEncode({
    'version': 1, 'ratio': _ratio, 'background': _background.toARGB32(),
    'textColor': _textColor.toARGB32(), 'textSize': _textSize, 'bold': _bold,
    'caption': _caption.text, 'mix': _mix,
    'layers': [for (final l in _layers) {'path': l.path, 'x': l.x, 'y': l.y, 'size': l.size, 'opacity': l.opacity, 'angle': l.angle, 'fill': l.fill}],
    'tracks': [for (final t in _tracks) {'path': t.path, 'volume': t.volume, 'start': t.start, 'end': t.end, 'delay': t.delay}],
  });
  void _flushDraft() {
    if (_restoring) return;
    _saveTimer?.cancel();
    final snapshot = _snapshot();
    if (snapshot == _lastSnapshot) return;
    _lastSnapshot = snapshot;
    _saveQueue = _saveQueue.then((_) async {
      try {
        final dir = await _draftDir();
        final temp = File('${dir.path}/draft.json.tmp');
        await temp.writeAsString(snapshot, flush: true);
        await temp.rename('${dir.path}/draft.json');
        if (mounted) super.setState(() => _saveStatus = 'تم الحفظ التلقائي');
      } catch (_) {
        if (_lastSnapshot == snapshot) _lastSnapshot = null;
        if (mounted) super.setState(() => _saveStatus = 'تعذر الحفظ التلقائي؛ أعد المحاولة');
      }
    });
  }
  Future<void> _restoreDraft() async {
    try {
      final dir = await _draftDir();
      final file = File('${dir.path}/draft.json');
      if (await file.exists()) {
        final d = jsonDecode(await file.readAsString()) as Map<String,dynamic>;
        if (d['version'] != 1) throw const FormatException('Unknown draft version');
        double n(dynamic v) => (v as num).toDouble();
        final layers = <_Layer>[];
        final tracks = <_Track>[];
        for (final l in (d['layers'] as List).take(30)) {
          final path = l['path'] as String;
          if (!await File(path).exists()) throw const FormatException('Missing image');
          layers.add(_Layer(path)..x = n(l['x'])..y = n(l['y'])..size = n(l['size'])..opacity = n(l['opacity'])..angle = n(l['angle'])..fill = l['fill'] == true);
        }
        for (final t in (d['tracks'] as List).take(12)) {
          final path = t['path'] as String;
          if (!await File(path).exists()) throw const FormatException('Missing audio');
          tracks.add(_Track(path)..volume = n(t['volume'])..start = n(t['start'])..end = n(t['end'])..delay = n(t['delay']));
        }
        if (!mounted) return;
        super.setState(() {
          _layers.addAll(layers); _tracks.addAll(tracks);
          _ratio = n(d['ratio']); _background = Color(d['background'] as int);
          _textColor = Color(d['textColor'] as int); _textSize = n(d['textSize']);
          _bold = d['bold'] == true; _caption.text = d['caption'] as String;
          _mix = d['mix'] == true; _saveStatus = 'تم استعادة المسودة المحفوظة';
        });
        _lastSnapshot = _snapshot();
      } else if (mounted) {
        super.setState(() => _saveStatus = 'الحفظ التلقائي مفعّل');
      }
    } catch (_) {
      if (mounted) super.setState(() => _saveStatus = 'تعذر استعادة المسودة؛ لم يتم حذفها');
    } finally {
      if (mounted) super.setState(() => _restoring = false);
    }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused || state == AppLifecycleState.detached) _flushDraft();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flushDraft();
    _saveTimer?.cancel();
    _player.dispose();
    _caption.dispose();
    super.dispose();
  }
  Future<void> _pick(bool audio) async {
    if (_busy) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: audio ? FileType.audio : FileType.image, allowMultiple: true);
      if (!mounted || result == null) return;
      final dir = await _draftDir();
      final assets = await Directory('${dir.path}/assets').create(recursive: true);
      final paths = <String>[];
      final capacity = audio ? 12 - _tracks.length : 30 - _layers.length;
      for (final file in result.files.take(capacity)) {
        final source = file.path;
        if (source == null) continue;
        final ext = (file.extension ?? '').replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
        final target = '${assets.path}/asset_${DateTime.now().microsecondsSinceEpoch}_${paths.length}.$ext';
        paths.add((await File(source).copy(target)).path);
      }
      if (!mounted) return;
      setState(() {
        for (final path in paths) {
          if (audio && _tracks.length < 12) {
            _tracks.add(_Track(path));
          } else if (!audio && _layers.length < 30) {
            final layer = _Layer(path);
            _layers.add(layer);
            _selected = layer;
          }
        }
        _result = null;
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر الاستيراد: $e');
    }
  }
  Future<Directory> _outputDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/WE_CUT/exports').create(recursive: true);
  }
  Future<Directory> _projectsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/WE_CUT/design_projects').create(recursive: true);
  }
  Future<void> _saveProject() async {
    if (_busy) return;
    setState(() { _busy = true; _message = 'جار حفظ المشروع'; });
    Directory? pending;
    try {
      final root = await _projectsDir();
      final dir = await Directory('${root.path}/project_${DateTime.now().microsecondsSinceEpoch}').create();
      pending = dir;
      Future<String> copy(String source, String name) async {
        final leaf = source.split('/').last;
        final dot = leaf.lastIndexOf('.');
        final ext = dot >= 0 ? leaf.substring(dot) : '';
        final safe = RegExp(r'^\.[a-zA-Z0-9]{1,8}$').hasMatch(ext) ? ext : '';
        final filename = '$name$safe';
        await File(source).copy('${dir.path}/$filename');
        return filename;
      }
      final layers = <Map<String, dynamic>>[];
      for (var i = 0; i < _layers.length; i++) {
        final l = _layers[i];
        layers.add({'file': await copy(l.path, 'image_$i'), 'x': l.x, 'y': l.y, 'size': l.size, 'opacity': l.opacity, 'angle': l.angle, 'fill': l.fill});
      }
      final tracks = <Map<String, dynamic>>[];
      for (var i = 0; i < _tracks.length; i++) {
        final t = _tracks[i];
        tracks.add({'file': await copy(t.path, 'audio_$i'), 'volume': t.volume, 'start': t.start, 'end': t.end, 'delay': t.delay});
      }
      final data = {'version': 1, 'ratio': _ratio, 'background': _background.toARGB32(), 'textColor': _textColor.toARGB32(), 'textSize': _textSize, 'bold': _bold, 'caption': _caption.text, 'mix': _mix, 'layers': layers, 'tracks': tracks};
      await File('${dir.path}/project.json.tmp').writeAsString(jsonEncode(data), flush: true);
      await File('${dir.path}/project.json.tmp').rename('${dir.path}/project.json');
      pending = null;
      if (mounted) setState(() => _message = 'تم حفظ المشروع مع ملفاته الأصلية');
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر حفظ المشروع: $e');
    } finally {
      try { await pending?.delete(recursive: true); } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }
  Future<void> _openProject() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final root = await _projectsDir();
      final files = await root.list().where((e) => e is Directory).cast<Directory>().toList();
      final projects = <Directory>[];
      for (final d in files) {
        if (await File('${d.path}/project.json').exists()) projects.add(d);
      }
      projects.sort((a,b) => b.path.compareTo(a.path));
      if (!mounted) return;
      if (projects.isEmpty) { setState(() => _message = 'لا توجد مشاريع محفوظة'); return; }
      final dir = await showDialog<Directory>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('فتح مشروع محفوظ (يستبدل التصميم الحالي)'),
        children: [for (final d in projects) SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx,d),
          child: Text(DateTime.fromMicrosecondsSinceEpoch(int.tryParse(d.path.split('_').last) ?? 0).toLocal().toString().split('.').first))],
      ));
      if (dir == null || !mounted) return;
      final data = jsonDecode(await File('${dir.path}/project.json').readAsString()) as Map<String,dynamic>;
      if (data['version'] != 1) throw const FormatException('نسخة مشروع غير مدعومة');
      double number(dynamic v) => (v as num).toDouble();
      Future<String> asset(dynamic value) async {
        final name = value as String;
        if (!RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(name) || name == '.' || name == '..') throw const FormatException('مسار غير صالح');
        final file = File('${dir.path}/$name');
        if (!await file.exists()) throw const FormatException('ملف من المشروع مفقود');
        return file.path;
      }
      final layers = <_Layer>[];
      final tracks = <_Track>[];
      for (final l in (data['layers'] as List).take(30)) {
        layers.add(_Layer(await asset(l['file']))..x = number(l['x']).clamp(-.8,.95).toDouble()..y = number(l['y']).clamp(-.8,.95).toDouble()..size = number(l['size']).clamp(.1,1.5).toDouble()..opacity = number(l['opacity']).clamp(0,1).toDouble()..angle = number(l['angle']).clamp(-180,180).toDouble()..fill = l['fill'] == true);
      }
      for (final t in (data['tracks'] as List).take(12)) {
        tracks.add(_Track(await asset(t['file']))..volume = number(t['volume']).clamp(0,1).toDouble()..start = number(t['start']).clamp(0,86400).toDouble()..end = number(t['end']).clamp(0,86400).toDouble()..delay = number(t['delay']).clamp(0,3600).toDouble());
      }
      final ratio = number(data['ratio']);
      if (![1.0,9/16,16/9,4/5].contains(ratio)) throw const FormatException('مقاس غير مدعوم');
      final background = Color(data['background'] as int);
      final textColor = Color(data['textColor'] as int);
      final textSize = number(data['textSize']).clamp(12,64).toDouble();
      final caption = data['caption'] as String;
      await _player.stop();
      if (mounted) setState(() {
        _layers..clear()..addAll(layers);
        _tracks..clear()..addAll(tracks);
        _ratio = ratio; _background = background; _textColor = textColor; _textSize = textSize;
        _bold = data['bold'] == true; _caption.text = caption; _mix = data['mix'] == true;
        _selected = null; _result = null; _message = 'تم فتح المشروع';
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر فتح المشروع: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _timing(_Track track) async {
    final start = TextEditingController(text: track.start.toString());
    final end = TextEditingController(text: track.end.toString());
    final delay = TextEditingController(text: track.delay.toString());
    final key = GlobalKey<FormState>();
    try {
      final result = await showDialog<List<double>>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('توقيت المسار بالثواني'),
        content: Form(key: key, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final entry in [(start,'بداية القص'),(end,'نهاية القص (0 = نهاية الملف)'),(delay,'تأخير بداية التشغيل (في الدمج المتزامن)')])
            TextFormField(controller: entry.$1, decoration: InputDecoration(labelText: entry.$2), keyboardType: const TextInputType.numberWithOptions(decimal: true),
              validator: (v) { final n = double.tryParse(v ?? ''); return n == null || !n.isFinite || n < 0 || n > (entry.$1 == delay ? 3600 : 86400) ? 'قيمة غير صالحة' : null; }),
          const Text('مثال: 10.5 = عشر ثوان ونصف'),
        ]))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          TextButton(onPressed: () {
            if (!key.currentState!.validate()) return;
            final a = double.parse(start.text), b = double.parse(end.text), c = double.parse(delay.text);
            if (b != 0 && b <= a) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('النهاية يجب أن تكون بعد البداية'))); return; }
            Navigator.pop(ctx,[a,b,c]);
          }, child: const Text('حفظ'))],
      ));
      if (mounted && result != null) setState(() { track.start = result[0]; track.end = result[1]; track.delay = result[2]; _result = null; });
    } finally { start.dispose(); end.dispose(); delay.dispose(); }
  }
  Future<File> _png(Directory dir) async {
    final boundary = _canvas.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1080 / boundary.size.width);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('تعذر إنشاء الصورة');
      return File('${dir.path}/design_${DateTime.now().microsecondsSinceEpoch}.png')
          .writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    } finally { image.dispose(); }
  }
  Future<void> _export(String kind) async {
    if (_busy) return;
    if (kind != 'png' && _tracks.isEmpty) {
      setState(() => _message = 'أضف ملفًا صوتيًا أولًا');
      return;
    }
    setState(() { _busy = true; _selected = null; _result = null; _message = 'جار التصدير'; });
    File? partial;
    File? temporaryImage;
    try {
      await _player.stop();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final dir = await _outputDir();
      if (kind == 'png') {
        partial = await _png(dir);
      } else {
        final args = <String>['-y'];
        for (final track in _tracks) { args.addAll(['-i', track.path]); }
        final filters = <String>[];
        for (var i = 0; i < _tracks.length; i++) {
          filters.add('[$i:a:0]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,asetpts=PTS-STARTPTS,volume=${_tracks[i].volume}[a$i]');
        }
        final labels = List.generate(_tracks.length, (i) => '[a$i]').join();
        if (_tracks.length == 1) {
          filters.add('${labels}anull[outa]');
        } else if (_mix) {
          filters.add('${labels}amix=inputs=${_tracks.length}:duration=longest:normalize=1[outa]');
        } else {
          filters.add('${labels}concat=n=${_tracks.length}:v=0:a=1[outa]');
        }
        final output = '${dir.path}/studio_${DateTime.now().microsecondsSinceEpoch}.$kind';
        partial = File(output);
        if (kind == 'mp4') {
          temporaryImage = await _png(dir);
          args.addAll(['-loop','1','-framerate','25','-i',temporaryImage.path]);
        }
        args.addAll(['-filter_complex', filters.join(';'), '-map', '[outa]']);
        if (kind == 'mp4') {
          args.addAll(['-map','${_tracks.length}:v:0','-vf','scale=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p','-c:v','libx264','-preset','veryfast','-shortest','-movflags','+faststart']);
        } else { args.add('-vn'); }
        args.addAll(['-c:a','aac','-b:a','192k',output]);
        final session = await FFmpegKit.executeWithArguments(args);
        if (!ReturnCode.isSuccess(await session.getReturnCode()) ||
            !await partial.exists() || await partial.length() == 0) {
          throw StateError('فشل ترميز الملف');
        }
      }
      final completed = partial;
      partial = null;
      if (mounted) setState(() { _result = completed; _message = 'تم التصدير'; });
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر التصدير: $e');
    } finally {
      try { if (partial != null && await partial.exists()) await partial.delete(); } catch (_) {}
      try { if (temporaryImage != null) await temporaryImage.delete(); } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }
  Future<void> _preview(String path) async {
    try { await _player.setFilePath(path); await _player.play(); }
    catch (e) { if (mounted) setState(() => _message = 'تعذرت المعاينة: $e'); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('استوديو التصميم والصوت')),
    body: _restoring ? const Center(child: CircularProgressIndicator()) : ListView(padding: const EdgeInsets.all(12), children: [
      ListTile(leading: const Icon(Icons.save_outlined), title: Text(_saveStatus), trailing: IconButton(icon: const Icon(Icons.save), onPressed: _flushDraft)),
      Wrap(spacing: 8, children: [
        OutlinedButton.icon(onPressed: _busy ? null : _saveProject, icon: const Icon(Icons.save), label: const Text('حفظ مشروع مستقل')),
        OutlinedButton.icon(onPressed: _busy ? null : _openProject, icon: const Icon(Icons.folder_open), label: const Text('فتح مشروع')),
        FilledButton.icon(onPressed: _busy ? null : () => _pick(false), icon: const Icon(Icons.add_photo_alternate), label: const Text('إضافة صور')),
        FilledButton.icon(onPressed: _busy ? null : () => _pick(true), icon: const Icon(Icons.library_music), label: const Text('إضافة صوتيات')),
      ]),
      DropdownButton<double>(value: _ratio, onChanged: _busy ? null : (v) => setState(() => _ratio = v!), items: const [
        DropdownMenuItem(value: 1.0, child: Text('مربع 1:1')),
        DropdownMenuItem(value: 9/16, child: Text('ريلز 9:16')),
        DropdownMenuItem(value: 16/9, child: Text('أفقي 16:9')),
        DropdownMenuItem(value: 4/5, child: Text('منشور 4:5')),
      ]),
      AspectRatio(aspectRatio: _ratio, child: LayoutBuilder(builder: (context, c) =>
        RepaintBoundary(key: _canvas, child: ColoredBox(color: _background, child: Stack(clipBehavior: Clip.hardEdge, children: [
          for (final layer in _layers)
            Positioned(left: layer.x*c.maxWidth, top: layer.y*c.maxHeight, width: layer.size*c.maxWidth, height: layer.size*c.maxWidth,
              child: GestureDetector(
                onTap: _busy ? null : () => setState(() => _selected = layer),
                onPanUpdate: _busy ? null : (d) => setState(() {
                  _selected = layer;
                  layer.x = (layer.x + d.delta.dx/c.maxWidth).clamp(-.8,.95).toDouble();
                  layer.y = (layer.y + d.delta.dy/c.maxHeight).clamp(-.8,.95).toDouble();
                }),
                child: DecoratedBox(decoration: BoxDecoration(border: _selected == layer ? Border.all(color: Colors.blue, width: 2) : null),
                  child: Opacity(opacity: layer.opacity, child: Image.file(File(layer.path), fit: BoxFit.contain, errorBuilder: (_,__,___) => const Icon(Icons.broken_image)))))),
          if (_caption.text.isNotEmpty) Positioned(left: 8, right: 8, bottom: 12, child: Text(_caption.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold, shadows: [Shadow(color: Colors.black, blurRadius: 5)]))),
        ]))))),
      Wrap(spacing: 8, children: [for (final color in [Colors.white, Colors.black, Colors.lightBlue.shade100, Colors.amber.shade100]) IconButton(onPressed: _busy ? null : () => setState(() => _background = color), icon: CircleAvatar(backgroundColor: color, child: const Icon(Icons.circle_outlined)))]),
      TextField(controller: _caption, enabled: !_busy, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'نص عربي على التصميم')),
      if (_selected != null) ...[
        const Text('حجم الصورة المحددة'),
        Slider(value: _selected!.size, min: .1, max: 1.5, onChanged: _busy ? null : (v) => setState(() => _selected!.size = v)),
        const Text('الشفافية'),
        Slider(value: _selected!.opacity, onChanged: _busy ? null : (v) => setState(() => _selected!.opacity = v)),
        Wrap(children: [
          TextButton(onPressed: _busy ? null : () => setState(() { final l = _selected!; _layers.remove(l); _layers.add(l); }), child: const Text('إلى الأمام')),
          TextButton(onPressed: _busy ? null : () => setState(() { final l = _selected!; _layers.remove(l); _layers.insert(0,l); }), child: const Text('إلى الخلف')),
          TextButton(onPressed: _busy ? null : () => setState(() { _layers.remove(_selected); _selected = null; }), child: const Text('حذف الصورة')),
        ]),
      ],
      const Divider(),
      SwitchListTile(title: const Text('دمج الصوتيات بالتزامن (إيقاف للتتابع)'), value: _mix, onChanged: _busy ? null : (v) => setState(() => _mix = v)),
      for (var i = 0; i < _tracks.length; i++) ...[
        ListTile(title: Text(_tracks[i].path.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
          leading: IconButton(icon: const Icon(Icons.play_arrow), onPressed: _busy ? null : () => _preview(_tracks[i].path)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(icon: const Icon(Icons.arrow_upward), onPressed: _busy || i == 0 ? null : () => setState(() { final t = _tracks.removeAt(i); _tracks.insert(i-1,t); })),
            IconButton(icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : () => setState(() => _tracks.removeAt(i))),
          ])),
        Slider(value: _tracks[i].volume, onChanged: _busy ? null : (v) => setState(() => _tracks[i].volume = v)),
      ],
      TextButton(onPressed: () => _player.stop(), child: const Text('إيقاف المعاينة')),
      if (_busy) const LinearProgressIndicator(),
      Wrap(spacing: 8, children: [
        FilledButton(onPressed: _busy ? null : () => _export('png'), child: const Text('تصدير PNG')),
        FilledButton(onPressed: _busy ? null : () => _export('m4a'), child: const Text('دمج وتصدير الصوت')),
        FilledButton(onPressed: _busy ? null : () => _export('mp4'), child: const Text('تصدير التصميم مع الصوت MP4')),
      ]),
      Text(_message),
      if (_result != null) ...[
        if (_result!.path.endsWith('.m4a')) TextButton(onPressed: () => _preview(_result!.path), child: const Text('معاينة الصوت المدمج')),
        OutlinedButton(onPressed: () => Share.shareXFiles([XFile(_result!.path)]), child: const Text('مشاركة الملف الناتج')),
      ],
    ]),
  );
}
