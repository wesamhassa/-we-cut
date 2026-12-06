import 'dart:convert';
import 'dart:io';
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
    _key.dispose(); _model.dispose(); _prompt.dispose();
    super.dispose();
  }
  Future<void> _send(bool test) async {
    if (_busy) return;
    final key = _key.text.trim(), model = _model.text.trim();
    final prompt = test ? 'Reply only with OK.' : _prompt.text.trim();
    if (_provider == 'محلي مجاني') {
      if (prompt.isEmpty) { setState(() => _answer = 'اكتب موضوع الفيديو أولًا'); return; }
      setState(() => _answer = test ? 'الوضع المحلي جاهز ولا يحتاج إلى إنترنت أو مفتاح' : 'قالب نشر محلي (ليس نموذج ذكاء اصطناعي):\n\nالعنوان: $prompt\n\nالوصف: نقدم لكم محتوى حول $prompt. شاركونا آراءكم واستفساراتكم.\n\nالوسوم: #WE_CUT #محتوى\n\nخطة التحرير: راجع البداية والنهاية، اضبط الصوت، أضف الترجمة، ثم عاين الفيديو قبل التصدير.');
      return;
    }
    if (key.isEmpty || model.isEmpty || prompt.isEmpty) {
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
      TextField(controller: _prompt, enabled: !_busy, maxLines: 5, decoration: const InputDecoration(labelText: 'اطلب عنوانًا أو وصفًا أو خطة مونتاج')),
      FilledButton(onPressed: _busy ? null : () => _send(false), child: const Text('إرسال للمساعد')),
      if (_busy) const LinearProgressIndicator(),
      SelectableText(_answer),
      OutlinedButton(onPressed: _busy || _answer.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: _answer)), child: const Text('نسخ الرد')),
      TextButton(onPressed: _busy ? null : () => setState(() { _key.clear(); _answer = ''; }), child: const Text('مسح المفتاح والرد')),
      const Text('هذه النسخة تقدم المساعدة النصية فقط؛ لا تتحكم في الملفات أو تنشر الفيديو تلقائيًا.'),
    ]),
  );
}
