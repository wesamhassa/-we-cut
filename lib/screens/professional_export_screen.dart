import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../services/export_destination_service.dart';
import '../services/pro_export_plan.dart';
import '../services/pro_export_service.dart';

class ProfessionalExportScreen extends StatefulWidget {
  const ProfessionalExportScreen({super.key, required this.source,
    required this.video, this.selectionStartMs, this.selectionEndMs});
  final File source;
  final bool video;
  final int? selectionStartMs, selectionEndMs;

  @override
  State<ProfessionalExportScreen> createState() => _ProfessionalExportScreenState();
}

class _ProfessionalExportScreenState extends State<ProfessionalExportScreen> {
  late String _format;
  String _mode = 'quality';
  int _maxEdge = 0, _fps = 0, _crf = 23, _videoKbps = 5000;
  int _audioKbps = 192, _sampleRate = 48000, _channels = 2;
  final _target = TextEditingController(text: '25');
  ProExportMedia? _media;
  ProExportJob? _job;
  File? _result;
  int? _resultBytes;
  bool _loading = true, _busy = false, _encoding = false, _cancelPending = false;
  bool _selection = false, _error = false;
  double _progress = 0;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _format = widget.video ? 'mp4' : 'mp3';
    _probe();
  }

  Future<void> _probe() async {
    try {
      final media = await ProExportMedia.probe(widget.source);
      if (widget.video ? !media.hasVideo : !media.hasAudio) {
        throw Exception('لا يحتوي الملف على المسار المطلوب.');
      }
      if (mounted) setState(() => _media = media);
    } catch (e) {
      if (mounted) setState(() { _error = true; _status = '$e'; });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _canSelect {
    final media = _media;
    final start = widget.selectionStartMs, end = widget.selectionEndMs;
    return media != null && start != null && end != null &&
      start >= 0 && end - start >= 200 && end <= media.durationMs + 100 &&
      (start > 0 || end < media.durationMs - 100);
  }

  int get _durationMs {
    if (!_selection || !_canSelect) return _media?.durationMs ?? 0;
    final end = widget.selectionEndMs!.clamp(0, _media!.durationMs).toInt();
    return end - widget.selectionStartMs!;
  }

  int? get _sizeRate => ProExportPlan.bitrateForSize(
    double.tryParse(_target.text.replaceAll(',', '.')) ?? 0,
    _durationMs, _media?.hasAudio == true ? _audioKbps : 0);

  ProExportPlan? get _plan {
    if (_media == null || (widget.video && _mode == 'size' && _sizeRate == null)) return null;
    return ProExportPlan(
      video: widget.video, format: _format, durationMs: _durationMs,
      hasAudio: _media!.hasAudio, selection: _selection && _canSelect,
      startMs: _selection && _canSelect ? widget.selectionStartMs! : 0,
      maxEdge: _maxEdge, fps: _fps, crf: _crf,
      videoKbps: !widget.video || _mode == 'quality' ? 0 : _mode == 'size' ? _sizeRate! : _videoKbps,
      audioKbps: _audioKbps, sampleRate: _sampleRate, channels: _channels,
    );
  }

  Future<void> _start() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    setState(() {
      _busy = true; _encoding = false; _cancelPending = false; _progress = 0;
      _status = 'اختيار وجهة الحفظ…'; _error = false;
    });
    try {
      if (!await ExportDestinationService.ensureConfigured(context)) {
        if (mounted) setState(() => _status = 'أُلغي اختيار وجهة الحفظ.');
        return;
      }
      if (!mounted) return;
      final job = ProExportJob();
      _job = job;
      setState(() { _result = null; _resultBytes = null; _encoding = true; _status = 'جاري ترميز الملف…'; });
      final file = await job.run(widget.source, plan, (fraction) {
        if (mounted) setState(() => _progress = fraction);
      });
      final bytes = await file.length();
      if (!mounted) return;
      setState(() {
        _result = file; _resultBytes = bytes; _encoding = false;
        _progress = 1; _status = 'تم الترميز؛ جاري حفظ الملف…';
      });
      await _saveResult();
    } on ProExportCancelled {
      if (mounted) setState(() => _status = 'أُلغي التصدير وأزيل الناتج غير المكتمل. المصدر محفوظ.');
    } catch (e) {
      if (mounted) setState(() { _error = true; _status = '$e'; });
    } finally {
      _job = null;
      if (mounted) setState(() {
        _busy = false; _encoding = false; _cancelPending = false;
      });
    }
  }

  Future<void> _saveResult() async {
    final result = _result;
    if (result == null) return;
    try {
      final location = await ExportDestinationService.save(context, result);
      if (!mounted) return;
      setState(() {
        _error = false;
        _status = location == null
            ? 'أُلغي اختيار وجهة الحفظ؛ الملف النهائي محفوظ محليًا ويمكن مشاركته.'
            : 'تم التصدير والحفظ في $location';
      });
    } catch (e) {
      if (mounted) setState(() {
        _error = true;
        _status = 'الترميز ناجح والملف محفوظ محليًا، لكن تعذر النسخ إلى الوجهة: $e';
      });
    }
  }

  Future<void> _cancel() async {
    final job = _job;
    if (job == null || _cancelPending || !_encoding) return;
    setState(() { _cancelPending = true; _status = 'جاري إلغاء التصدير…'; });
    try { await job.cancel(); } catch (_) {
      if (mounted && _encoding) setState(() {
        _cancelPending = false; _status = 'لم يستجب المحرك بعد؛ انتظر اكتمال الإلغاء.';
      });
    }
  }

  @override
  void dispose() {
    _job?.cancel().catchError((Object _) {});
    _target.dispose();
    super.dispose();
  }

  Widget _choice<T>(String label, T value, Map<T, String> options, ValueChanged<T> change) {
    return Padding(padding: const EdgeInsets.only(bottom: 12), child:
      DropdownButtonFormField<T>(
        value: value, isExpanded: true,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        items: options.entries.map((e) => DropdownMenuItem<T>(
          value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))).toList(),
        onChanged: _busy ? null : (v) { if (v != null) setState(() => change(v)); },
      ));
  }

  String _duration(int ms) {
    final d = Duration(milliseconds: ms);
    return '${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
  }

  String _mb(int bytes) => '${(bytes / 1000000).toStringAsFixed(2)} MB';

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final estimate = plan?.estimatedMb;
    final variableAudio = !widget.video && ['wav', 'flac'].contains(_format);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('التصدير الاحترافي'), actions: [
          IconButton(tooltip: 'وجهة الحفظ',
            onPressed: _busy ? null : () => ExportDestinationService.chooseDestination(context),
            icon: const Icon(Icons.folder_open_outlined)),
        ]),
        body: SafeArea(child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
            if (_media != null) ...[
              Text(p.basename(widget.source.path), maxLines: 2, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium),
              Text('المدة: ${_duration(_durationMs)}  •  حجم المصدر: ${_mb(_media!.bytes)}'),
              if (_canSelect) SwitchListTile(
                contentPadding: EdgeInsets.zero, title: const Text('تصدير الجزء المحدد فقط'),
                value: _selection, onChanged: _busy ? null : (v) => setState(() => _selection = v)),
              const SizedBox(height: 16),
              _choice<String>('صيغة الملف', _format, widget.video
                ? const {'mp4': 'MP4 — H.264 (الأوسع توافقًا)', 'mov': 'MOV — H.264', 'mkv': 'MKV — H.264'}
                : const {'mp3': 'MP3 — مشاركة', 'm4a': 'M4A — AAC', 'wav': 'WAV — PCM 16-bit', 'flac': 'FLAC — ضغط دون فقد'},
                (v) => _format = v),
              if (widget.video) ...[
                _choice<int>('أقصى طول ضلع (دون تكبير)', _maxEdge,
                  const {0: 'أبعاد المصدر', 854: '854 px', 1280: '1280 px', 1920: '1920 px', 3840: '3840 px'},
                  (v) => _maxEdge = v),
                _choice<int>('معدل الإطارات', _fps, const {0: 'معدل المصدر', 24: '24 fps', 25: '25 fps', 30: '30 fps', 60: '60 fps'}, (v) => _fps = v),
                _choice<String>('طريقة ضبط الجودة والحجم', _mode,
                  const {'quality': 'جودة ثابتة (CRF)', 'bitrate': 'معدل بيانات محدد', 'size': 'حجم مستهدف تقريبي (MB)'},
                  (v) => _mode = v),
                if (_mode == 'quality') _choice<int>('جودة الصورة', _crf,
                  const {18: 'عالية جدًا', 23: 'متوازنة', 28: 'ضغط متوسط', 34: 'ضغط قوي'}, (v) => _crf = v),
                if (_mode == 'bitrate') _choice<int>('معدل بيانات الصورة', _videoKbps,
                  const {1000: '1 Mbps', 2500: '2.5 Mbps', 5000: '5 Mbps', 8000: '8 Mbps', 12000: '12 Mbps', 20000: '20 Mbps'}, (v) => _videoKbps = v),
                if (_mode == 'size') Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(controller: _target, enabled: !_busy,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'الحجم المستهدف (MB)', border: const OutlineInputBorder(),
                      errorText: _sizeRate == null ? 'اختر حجمًا مناسبًا لمدة الملف (150–30000 kbps).' : null),
                    onChanged: (_) => setState(() {}))),
              ] else ...[
                _choice<int>('معدل أخذ العينات', _sampleRate, const {44100: '44.1 kHz', 48000: '48 kHz'}, (v) => _sampleRate = v),
                _choice<int>('القنوات', _channels, const {1: 'أحادي Mono', 2: 'ثنائي Stereo'}, (v) => _channels = v),
              ],
              if (!variableAudio && _media!.hasAudio)
                _choice<int>('معدل بيانات الصوت', _audioKbps,
                  const {96: '96 kbps', 128: '128 kbps', 192: '192 kbps', 256: '256 kbps', 320: '320 kbps'}, (v) => _audioKbps = v),
              Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(estimate == null ? 'الحجم: يتحدد عند الترميز'
                    : 'الحجم المتوقع: ${estimate.toStringAsFixed(2)} MB',
                    style: Theme.of(context).textTheme.titleMedium),
                  if (widget.video && _mode == 'size' && _sizeRate != null)
                    Text('معدل الصورة المحسوب: ${_sizeRate!} kbps'),
                  const Text('الحجم تقديري. يحافظ التطبيق على الملف المصدر.'),
                  if (widget.video && _fps == 60)
                    const Text('اختيار 60 إطارًا قد يكرر الإطارات إذا كان المصدر أقل.'),
                ],
              ))),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _busy || plan == null ? null : _start,
                icon: const Icon(Icons.ios_share_rounded), label: const Text('بدء التصدير')),
              if (_busy) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: _encoding ? _progress : null),
                if (_encoding) Text('${(_progress * 100).floor()}% — ترميز الملف'),
                if (_encoding) OutlinedButton.icon(onPressed: _cancelPending ? null : _cancel,
                  icon: const Icon(Icons.cancel_outlined), label: const Text('إلغاء التصدير')),
                if (!_encoding) const Text('انتظر اختيار الوجهة أو انتهاء كتابة الملف.'),
              ],
            ],
            if (_status.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_status, style: TextStyle(color: _error ? Theme.of(context).colorScheme.error : null))),
            if (_result != null && _resultBytes != null) ...[
              Card(child: ListTile(leading: const Icon(Icons.check_circle_outline),
                title: Text(p.basename(_result!.path)), subtitle: Text('الحجم الفعلي: ${_mb(_resultBytes!)}'))),
              OutlinedButton.icon(onPressed: _busy ? null : () async {
                setState(() => _busy = true);
                try { await _saveResult(); } finally { if (mounted) setState(() => _busy = false); }
              }, icon: const Icon(Icons.save_alt), label: const Text('حفظ نسخة في الوجهة المختارة')),
              OutlinedButton.icon(onPressed: _busy ? null : () async {
                try { await Share.shareXFiles([XFile(_result!.path)]); }
                catch (e) { if (mounted) setState(() { _error = true; _status = 'تعذرت المشاركة: $e'; }); }
              }, icon: const Icon(Icons.share_outlined), label: const Text('مشاركة الملف النهائي')),
            ],
          ])),
      ),
    );
  }
}
