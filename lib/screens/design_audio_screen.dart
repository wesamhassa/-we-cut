import 'dart:io';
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
  double x = .1, y = .1, size = .65, opacity = 1;
}
class _Track {
  _Track(this.path);
  final String path;
  double volume = 1;
}
class DesignAudioScreen extends StatefulWidget {
  const DesignAudioScreen({super.key});
  @override
  State<DesignAudioScreen> createState() => _DesignAudioScreenState();
}
class _DesignAudioScreenState extends State<DesignAudioScreen> {
  final _canvas = GlobalKey();
  final _layers = <_Layer>[];
  final _tracks = <_Track>[];
  final _player = AudioPlayer();
  final _caption = TextEditingController();
  _Layer? _selected;
  double _ratio = 1;
  Color _background = Colors.white;
  bool _busy = false, _mix = true;
  File? _result;
  String _message = '';
  @override
  void dispose() {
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
      setState(() {
        for (final file in result.files) {
          final path = file.path;
          if (path == null) continue;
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
    body: ListView(padding: const EdgeInsets.all(12), children: [
      Wrap(spacing: 8, children: [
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
