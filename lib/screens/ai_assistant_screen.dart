import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../services/ffmpeg_service.dart';
import '../services/media_import_service.dart';
import 'audio_panel_screen.dart';
import 'video_panel_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class AiAssistantScreen extends StatefulWidget {
  const AiAssistantScreen({super.key});
  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}
class _AiAssistantScreenState extends State<AiAssistantScreen> {
  final _key = TextEditingController();
  final _model = TextEditingController(text: 'بدون نموذج خارجي');
  final _prompt = TextEditingController();
  String _provider = 'محلي مجاني', _answer = '';
  bool _busy = false;
  String? _media;
  File? _output;
  String _action = 'extract';
  final _start = TextEditingController(text: '0');
  final _end = TextEditingController(text: '30');
  bool get _audioOutput => _action == 'extract' || _action == 'trimAudio';
  Future<void> _pickMedia() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['mp4','mov','mkv','webm','mp3','wav','m4a','aac','flac']);
      if(result==null||!mounted)return;
      final media=await MediaImportService.importPickedFile(pickedFile:result.files.single,subFolder:'ai_media',prefix:'ai',fallbackExtension:'mp4');
      if(mounted)setState((){_media=media.path;_output=null;});
    } catch (_) { if (mounted) setState(() => _answer = 'تعذر اختيار الملف'); }
  }
  Future<void> _executeEdit() async {
    final input = _media;
    if (_busy || input == null) return;
    final action = _action;
    final start = int.tryParse(_start.text), end = int.tryParse(_end.text);
    if (action.startsWith('trim') && (start == null || end == null || start < 0 || end <= start || end > 86400)) {
      setState(() => _answer = 'أدخل بداية ونهاية صحيحتين بالثواني'); return;
    }
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('تأكيد المونتاج'), content: const Text('سيتم إنشاء ملف جديد مع الاحتفاظ بالأصل.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تنفيذ'))]));
    if (approved != true || !mounted || _busy) return;
    setState(() { _busy = true; _output = null; });
    try {
      final File result;
      switch (action) {
        case 'extract': result = await FFmpegService.extractAudio(videoPath: input); break;
        case 'compress': result = await FFmpegService.compressVideo(input: input); break;
        case 'trimAudio': result = await FFmpegService.trimAudio(input: input, start: Duration(seconds: start!), end: Duration(seconds: end!)); break;
        case 'trimVideo': result = await FFmpegService.trimVideo(input: input, start: Duration(seconds: start!), end: Duration(seconds: end!)); break;
        default: throw StateError('Unknown action');
      }
      if (mounted) setState(() { _output = result; _answer = 'تم إنشاء الملف الجديد'; });
    } catch (_) { if (mounted) setState(() => _answer = 'تعذر تنفيذ المونتاج. تحقق من نوع الملف والتوقيتات.'); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  HttpClient? _client;
  static const _endpoints = {
    'محلي مجاني': '',
    'OpenAI': 'https://api.openai.com/v1/chat/completions',
    'DeepSeek': 'https://api.deepseek.com/chat/completions',
    'Groq': 'https://api.groq.com/openai/v1/chat/completions',
    'OpenRouter': 'https://openrouter.ai/api/v1/chat/completions',
  };
  static const _models = {
    'محلي مجاني': 'بدون نموذج خارجي',
    'OpenAI': 'gpt-4o-mini', 'DeepSeek': 'deepseek-chat',
    'Groq': 'llama-3.3-70b-versatile', 'OpenRouter': 'openai/gpt-4o-mini',
  };
  @override
  void dispose() {
    _client?.close(force: true);
    _key.dispose(); _model.dispose(); _prompt.dispose(); _start.dispose(); _end.dispose();
    super.dispose();
  }
  Future<void> _pasteCommand() async {
    if (_busy) return;
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _busy) return;
    final command = clipboard?.text?.trim() ?? '';
    if (command.isEmpty || command.length > 4096) {
      setState(() => _answer = 'انسخ أمر مونتاج نصياً صالحاً أولاً.');
      return;
    }
    _prompt.text = command;
    if (!_prepareArabicCommand(command)) {
      setState(() => _answer = 'تم لصق الطلب. راجعه قبل إرساله للمساعد.');
    }
  }

  bool _prepareArabicCommand(String raw) {
    var command = raw.trim().replaceAll(RegExp(r'[أإآ]'), 'ا').replaceAll(RegExp(r'[\u064B-\u065F]'), '');
    const arabic = '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < arabic.length; i++) {
      command = command.replaceAll(arabic[i], (i % 10).toString());
    }
    String? action;
    if (RegExp(r'^(استخرج|استخراج|حول الفيديو الى صوت)').hasMatch(command)) {
      action = 'extract';
    } else if (RegExp(r'^(اضغط|ضغط|قلل حجم) الفيديو').hasMatch(command)) {
      action = 'compress';
    } else if (RegExp(r'^(قص|اقطع) (الصوت|الفيديو)').hasMatch(command)) {
      action = command.contains('الصوت') ? 'trimAudio' : 'trimVideo';
      final match = RegExp(r'من\s+(\d{1,5}(?::\d{2})?)\s+(?:الى|حتى)\s+(\d{1,5}(?::\d{2})?)').firstMatch(command);
      int? seconds(String value) {
        final parts = value.split(':').map(int.parse).toList();
        if (parts.length == 1) return parts.first;
        if (parts.last >= 60) return null;
        return parts.first * 60 + parts.last;
      }
      final start = match == null ? null : seconds(match.group(1)!);
      final end = match == null ? null : seconds(match.group(2)!);
      if (start == null || end == null || start >= end || end > 86400) {
        setState(() => _answer = 'حدد التوقيت مثل: قص الفيديو من 0:10 إلى 1:20');
        return true;
      }
      _start.text = start.toString();
      _end.text = end.toString();
    }
    if (action == null) return false;
    setState(() {
      _action = action!;
      _output = null;
      _answer = 'تم تجهيز العملية. راجع الاختيار والتوقيتات أدناه، واختر الملف ثم اضغط تنفيذ المونتاج للتأكيد.';
    });
    return true;
  }
  Future<void> _send(bool test) async {
    if (_busy) return;
    final key = _key.text.trim(), model = _model.text.trim();
    final prompt = test ? 'Reply only with OK.' : _prompt.text.trim();
    if (!test && _prepareArabicCommand(prompt)) return;
    if (_provider == 'محلي مجاني') {
      if (prompt.isEmpty) { setState(() => _answer = 'اكتب موضوع الفيديو أولًا'); return; }
      setState(() => _answer = test ? 'الوضع المحلي جاهز ولا يحتاج إلى إنترنت أو مفتاح' : 'قالب نشر محلي (ليس نموذج ذكاء اصطناعي):\n\nالعنوان: $prompt\n\nالوصف: نقدم لكم محتوى حول $prompt. شاركونا آراءكم واستفساراتكم.\n\nالوسوم: #WE_CUT #محتوى\n\nخطة التحرير: راجع البداية والنهاية، اضبط الصوت، أضف الترجمة، ثم عاين الفيديو قبل التصدير.');
      return;
    }
    if (key.isEmpty || key.length>4096 || key.contains(RegExp(r'[\r\n]')) || model.isEmpty || model.length>200 || prompt.isEmpty || prompt.length>20000) {
      setState(() => _answer = 'أدخل المفتاح والنموذج والأمر أولًا'); return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    _client = client;
    setState(() { _busy = true; _answer = ''; });
    try {
      final request = await client.postUrl(Uri.parse(_endpoints[_provider]!));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'model': model, 'messages': [
        {'role': 'system', 'content': 'أنت مساعد WE CUT للمونتاج. أجب بالعربية وساعد في كتابة العناوين والوصف والوسوم وخطط التحرير. لا تدّع تنفيذ عمليات على الملفات أو النشر.'},
        {'role': 'user', 'content': prompt}
      ]}));
      final response = await request.close().timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        if (mounted) setState(() => _answer = 'تعذر الاتصال: HTTP ${response.statusCode}. تحقق من المفتاح والنموذج والرصيد.');
        return;
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) throw const FormatException();
        bytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes));
      final answer = data['choices'][0]['message']['content'];
      if (answer is! String || answer.trim().isEmpty) throw const FormatException();
      if (mounted) setState(() => _answer = test ? 'نجح الاتصال بالمزود' : answer);
    } catch (_) {
      if (mounted) setState(() => _answer = 'تعذر الاتصال أو قراءة الرد. تحقق من الإنترنت والإعدادات.');
    } finally {
      client.close(force: true); _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('WE CUT AI')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('المفتاح يُستخدم في هذه الجلسة فقط ويُرسل مباشرة إلى المزود المختار عبر HTTPS. قد تُحسب رسوم على الطلبات. لا ترسل معلومات حساسة.'),
      DropdownButton<String>(value: _provider, isExpanded: true, items: _endpoints.keys.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(), onChanged: _busy ? null : (v) { if (v != null) setState(() { _provider = v; _key.clear(); _model.text = _models[v]!; _answer = ''; }); }),
      const Text('الوضع المحلي مجاني بلا مفتاح ويقدم قوالب ثابتة. قد يوفر Groq وOpenRouter نماذج مجانية بحدود استخدام متغيرة؛ يلزم مفتاح.'),
      TextField(controller: _key, enabled: !_busy && _provider != 'محلي مجاني', obscureText: true, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(labelText: 'API Key')),
      TextField(controller: _model, enabled: !_busy && _provider != 'محلي مجاني', decoration: const InputDecoration(labelText: 'اسم النموذج')),
      OutlinedButton(onPressed: _busy ? null : () => _send(true), child: const Text('اختبار الاتصال')),
      TextField(controller: _prompt, enabled: !_busy, maxLines: 5, decoration: const InputDecoration(labelText: 'اطلب وصفًا أو اكتب أمر مونتاج بالعربية')),
      OutlinedButton.icon(onPressed: _busy ? null : _pasteCommand, icon: const Icon(Icons.content_paste), label: const Text('استقبال أمر من الحافظة')),
      FilledButton(onPressed: _busy ? null : () => _send(false), child: const Text('إرسال للمساعد')),
      if (_busy) const LinearProgressIndicator(),
      SelectableText(_answer),
      OutlinedButton(onPressed: _busy || _answer.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: _answer)), child: const Text('نسخ الرد')),
      TextButton(onPressed: _busy ? null : () => setState(() { _key.clear(); _answer = ''; }), child: const Text('مسح المفتاح والرد')),
      const Divider(),
      const Text('أدوات تنفيذ محلية مجانية — اختر العملية يدويًا أو اكتب: قص الفيديو من 0:10 إلى 1:20، أو استخرج الصوت، أو اضغط الفيديو. التنفيذ بعد التأكيد.'),
      OutlinedButton(onPressed: _busy ? null : _pickMedia, child: const Text('اختيار ملف للمونتاج')),
      if (_media != null) Text(_media!.split('/').last),
      DropdownButton<String>(value: _action, isExpanded: true, items: const [
        DropdownMenuItem(value: 'extract', child: Text('استخراج MP3 من الفيديو')),
        DropdownMenuItem(value: 'compress', child: Text('ضغط الفيديو')),
        DropdownMenuItem(value: 'trimAudio', child: Text('قص الصوت')),
        DropdownMenuItem(value: 'trimVideo', child: Text('قص الفيديو')),
      ], onChanged: _busy ? null : (v) { if (v != null) setState(() { _action = v; _output = null; }); }),
      if (_action.startsWith('trim')) ...[
        TextField(controller: _start, enabled: !_busy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'البداية بالثواني')),
        TextField(controller: _end, enabled: !_busy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'النهاية بالثواني')),
      ],
      FilledButton(onPressed: _busy || _media == null ? null : _executeEdit, child: const Text('تنفيذ المونتاج')),
      if (_output != null && !_busy) ...[
        OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _audioOutput ? AudioPanelScreen(sharedPath: _output!.path) : VideoPanelScreen(sharedPath: _output!.path))), child: const Text('معاينة وتحرير الناتج')),
        OutlinedButton(onPressed: () => Share.shareXFiles([XFile(_output!.path)]), child: const Text('مشاركة الناتج')),
      ],
    ]),
  );
}
