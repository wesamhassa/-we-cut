import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

class AccountScreen extends StatefulWidget {
  static final sessionChanges = ValueNotifier<bool>(false);
  final bool gateway;
  static bool get signedIn => _AccountScreenState._sessionToken != null;
  static Future<dynamic> cloudRequest(String method, {Map<String, dynamic>? body}) => _AccountScreenState.cloudRequest(method, body: body);
  static Future<dynamic> pendingCommands() => _AccountScreenState.cloudRequest('GET', commands: true);
  const AccountScreen({super.key, this.gateway = false});
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  static const _base = 'https://nrzeexrnnrqqudxuphnt.supabase.co/auth/v1';
  static const _publishable = 'sb_publishable_hZsBUBrVYTD4MHHbxWFHww_IXbdaYYV';
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String _status = '';
  static String? _sessionToken;
  String? get _accessToken => _sessionToken;
  set _accessToken(String? value) {
    _sessionToken = value;
    AccountScreen.sessionChanges.value = value != null;
  }
  HttpClient? _client;

  Future<void> _resendConfirmation() async {
    if (_busy || _accessToken != null) return;
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _status = 'أدخل البريد الإلكتروني أولاً.');
      return;
    }
    setState(() { _busy = true; _status = ''; });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _client = client;
    try {
      final request = await client.postUrl(Uri.parse('$_base/resend'));
      request.followRedirects = false;
      request.headers.set('apikey', _publishable);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'type': 'signup', 'email': email}));
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (!mounted) return;
      setState(() => _status = response.statusCode >= 200 && response.statusCode < 300
          ? 'إذا كان الحساب يحتاج إلى تأكيد، راجع بريدك ومجلد الرسائل غير المرغوب فيها.'
          : response.statusCode == 429 ? 'محاولات كثيرة. حاول لاحقاً.' : 'تعذر إرسال الطلب. تحقق من البريد وحاول لاحقاً.');
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر الاتصال بخدمة الحساب.');
    } finally {
      client.close(force: true);
      _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    final token = _accessToken;
    if (token == null) return;
    setState(() => _busy = true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _client = client;
    var revoked = false;
    try {
      final request = await client.postUrl(Uri.parse('$_base/logout?scope=local'));
      request.followRedirects = false;
      request.headers.set('apikey', _publishable);
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close().timeout(const Duration(seconds: 15));
      revoked = response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      // Local logout still works offline.
    } finally {
      client.close(force: true);
      _client = null;
      if (mounted) {
        setState(() {
          _commands = [];
          _commandsLoaded = false;
          _password.clear();
          _busy = false;
          _status = revoked ? 'تم تسجيل الخروج.' : 'تم تسجيل الخروج محلياً؛ تعذر تأكيد إنهاء الجلسة على الخادم.';
          if (_accessToken == token) _accessToken = null;
        });
      } else if (_sessionToken == token) {
        _sessionToken = null;
        AccountScreen.sessionChanges.value = false;
      }
    }
  }

  Future<void> _authenticate(bool signup) async {
    final email = _email.text.trim();
    final password = _password.text;
    if (_busy) return;
    if (!email.contains('@') || password.isEmpty || (signup && password.length < 8)) {
      setState(() => _status = 'أدخل بريداً صحيحاً وكلمة مرور. لإنشاء حساب يلزم 8 أحرف على الأقل.');
      return;
    }
    setState(() { _busy = true; _status = ''; });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _client = client;
    try {
      final request = await client.postUrl(Uri.parse(_base + (signup ? '/signup' : '/token?grant_type=password')));
      request.followRedirects = false;
      request.headers.set('apikey', _publishable);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'email': email, 'password': password}));
      final response = await request.close().timeout(const Duration(seconds: 30));
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > 1048576) throw const FormatException();
        bytes.addAll(chunk);
      }
      if (!mounted) return;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = response.statusCode == 429 ? 'محاولات كثيرة. حاول لاحقاً.' : 'تعذر التسجيل أو الدخول. تحقق من البيانات وتأكيد البريد، أو حاول لاحقاً.';
        setState(() => _status = message);
        return;
      }
      final data = jsonDecode(utf8.decode(bytes));
      final token = data is Map ? data['access_token'] : null;
      if (!signup && (token is! String || token.isEmpty)) throw const FormatException();
      setState(() {
        _accessToken = token is String && token.isNotEmpty ? token : null;
        _status = _accessToken != null ? 'تم تسجيل الدخول حتى إغلاق التطبيق أو انتهاء الجلسة.' : 'إذا كان التسجيل متاحاً، راجع بريدك للتأكيد ثم سجل الدخول.';
        _password.clear();
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر الاتصال بخدمة الحساب.');
    } finally {
      client.close(force: true);
      _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<dynamic> cloudRequest(String method, {Map<String, dynamic>? body, bool commands = false}) async {
    final token = _sessionToken;
    if (token == null) throw StateError('Sign in first');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      if (commands && method != 'GET') throw StateError('Read only');
      final uri = Uri.parse(commands ? 'https://nrzeexrnnrqqudxuphnt.supabase.co/rest/v1/wecut_remote_commands' : 'https://nrzeexrnnrqqudxuphnt.supabase.co/rest/v1/wecut_transcripts')
          .replace(queryParameters: commands ? {'select':'id,operation,parameters,expires_at','status':'eq.pending','expires_at':'gt.${DateTime.now().toUtc().toIso8601String()}','order':'created_at.desc','limit':'20'} : method == 'GET' ? {'select':'id,title,snapshot,created_at','order':'created_at.desc','limit':'10'} : null);
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      request.headers.set('apikey', _publishable);
      request.headers.set('Authorization', 'Bearer $token');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.headers.set('Prefer', 'return=minimal');
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode == 401) {
        if (_sessionToken == token) {
          _sessionToken = null;
          AccountScreen.sessionChanges.value = false;
        }
        throw StateError('Session expired');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) throw HttpException('Cloud request failed');
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 20))) {
        if (bytes.length + chunk.length > 24 * 1024 * 1024) throw const FormatException();
        bytes.addAll(chunk);
      }
      if (_sessionToken != token) throw StateError('Session changed');
      return bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes));
    } finally { client.close(force: true); }
  }

  List<Map<String, dynamic>> _commands = [];
  bool _commandsLoaded = false;

  Future<void> _loadCommands() async {
    if (_busy || _accessToken == null) return;
    setState(() { _busy = true; _commands = []; _commandsLoaded = false; _status = ''; });
    try {
      final data = await AccountScreen.pendingCommands();
      if (data is! List) throw const FormatException();
      if (!mounted || _accessToken == null) return;
      setState(() {
        _commands = data.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _commandsLoaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر جلب الأوامر. تحقق من الاتصال والجلسة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _operationLabel(dynamic operation) => const {
    'trim_audio': 'قص الصوت',
    'trim_video': 'قص الفيديو',
    'extract_audio': 'استخراج الصوت',
    'compress_video': 'ضغط الفيديو',
  }[operation] ?? 'أمر غير مدعوم';

  @override
  void dispose() {
    _client?.close(force: true);
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('حساب WE CUT')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      if (widget.gateway) ...[
        const SizedBox(height: 24),
        const Icon(Icons.movie_creation_outlined, size: 72),
        const Center(child: Text('WE CUT', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold))),
        const Center(child: Text('مرحباً بك في استوديو المونتاج')),
        const SizedBox(height: 24),
      ],
      Text(widget.gateway ? 'سجل الدخول بالبريد الإلكتروني وكلمة المرور أو أنشئ حساباً جديداً.' : 'جلسة الحساب مؤقتة داخل التطبيق، ولا يتم رفع ملفاتك تلقائياً.'),
      const SizedBox(height: 16),
      TextField(controller: _email, enabled: !_busy && _accessToken == null, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
      const SizedBox(height: 12),
      TextField(controller: _password, enabled: !_busy && _accessToken == null, obscureText: !_showPassword, autocorrect: false, enableSuggestions: false, decoration: InputDecoration(labelText: 'كلمة المرور', suffixIcon: IconButton(tooltip: _showPassword ? 'إخفاء كلمة المرور' : 'إظهار كلمة المرور', onPressed: _busy ? null : () => setState(() => _showPassword = !_showPassword), icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility)))),
      const SizedBox(height: 16),
      if (_accessToken == null) ...[
        FilledButton(onPressed: _busy ? null : () => _authenticate(false), child: const Text('تسجيل الدخول')),
        OutlinedButton(onPressed: _busy ? null : () => _authenticate(true), child: const Text('إنشاء حساب')),
        TextButton(onPressed: _busy ? null : _resendConfirmation, child: const Text('إعادة إرسال رسالة التأكيد')),
      ] else ...[
        OutlinedButton(onPressed: _busy ? null : _signOut, child: const Text('تسجيل الخروج')),
        const Divider(),
        const Text('الأوامر الذكية الواردة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
        const Text('عرض للمراجعة فقط. لن ينفذ التطبيق أي أمر أو يرفع أي ملف تلقائياً.'),
        FilledButton.icon(onPressed: _busy ? null : _loadCommands, icon: const Icon(Icons.refresh), label: const Text('جلب الأوامر')),
        if (_commandsLoaded && _commands.isEmpty) const Text('لا توجد أوامر معلقة.'),
        for (final command in _commands)
          Card(child: ListTile(
            title: Text(_operationLabel(command['operation'])),
            subtitle: Text('انتهاء الصلاحية: ${command['expires_at'] ?? '-'}'),
            trailing: const Icon(Icons.visibility),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(_operationLabel(command['operation'])),
                content: SingleChildScrollView(child: SelectableText(const JsonEncoder.withIndent('  ').convert(command['parameters']))),
                actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
              ),
            ),
          )),
      ],
      if (_busy) const LinearProgressIndicator(),
      Text(_status),
    ]),
  );
}
