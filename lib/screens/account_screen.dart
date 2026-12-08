import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

class AccountScreen extends StatefulWidget {
  static final sessionChanges = ValueNotifier<bool>(false);
  static final guestChanges = ValueNotifier<bool>(false);
  static bool get canEdit => signedIn || guestChanges.value;
  static Future<void> initializeAuth() async {
    await Supabase.initialize(
      url: 'https://nrzeexrnnrqqudxuphnt.supabase.co',
      publishableKey: _AccountScreenState._publishable,
      authOptions: const FlutterAuthClientOptions(authFlowType: AuthFlowType.pkce),
    );
    final auth = Supabase.instance.client.auth;
    _AccountScreenState._sessionToken = auth.currentSession?.accessToken;
    sessionChanges.value = signedIn;
    auth.onAuthStateChange.listen((event) {
      _AccountScreenState._sessionToken = event.session?.accessToken;
      sessionChanges.value = signedIn;
    }, onError: (Object error) { /* Network errors must not crash the app. */ });
  }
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
  final _otp = TextEditingController();
  String? _otpEmail;

  @override
  void initState() {
    super.initState();
    AccountScreen.sessionChanges.addListener(_refreshSession);
  }

  void _refreshSession() {
    if (mounted) setState(() {});
  }

  Future<void> _sendOtp() async {
    if (_busy || _accessToken != null) return;
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _status = 'أدخل بريدك الإلكتروني الصحيح أولاً.');
      return;
    }
    setState(() { _busy = true; _status = ''; _otpEmail = null; _otp.clear(); });
    try {
      await Supabase.instance.client.auth.signInWithOtp(email: email, emailRedirectTo: 'com.wecut.app://login-callback');
      if (mounted) setState(() {
        _otpEmail = email;
        _status = 'راجع بريدك. أدخل رمز التحقق إذا وصل، أو افتح رابط الدخول إذا كانت الرسالة تحتوي على رابط.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر إرسال رسالة الدخول. حاول لاحقاً.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyOtp() async {
    final email = _otpEmail;
    final token = _otp.text.trim();
    if (_busy || email == null || _accessToken != null) return;
    if (!RegExp(r'^\d{6,10}
  bool _busy = false;
  bool _showPassword = false;
  String _status = '';
  static String? _sessionToken;
  String? get _accessToken => _sessionToken;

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

  Future<void> _googleSignIn() async {
    if (_busy || _accessToken != null) return;
    setState(() { _busy = true; _status = ''; });
    try {
      final opened = await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: 'com.wecut.app://login-callback',
        authScreenLaunchMode: LaunchMode.externalApplication,
        queryParams: {'prompt': 'select_account'},
      );
      if (mounted) setState(() => _status = opened
          ? 'أكمل تسجيل الدخول في المتصفح ثم عد إلى التطبيق.'
          : 'تعذر فتح المتصفح. حاول مرة أخرى.');
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر بدء تسجيل الدخول باستخدام Google.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      if (mounted) setState(() {
        _commands = [];
        _commandsLoaded = false;
        _password.clear();
        _status = 'تم تسجيل الخروج.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر تسجيل الخروج. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _busy = false);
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
    try {
      final auth = Supabase.instance.client.auth;
      final result = signup
          ? await auth.signUp(email: email, password: password)
          : await auth.signInWithPassword(email: email, password: password);
      if (mounted) setState(() {
        _status = result.session != null ? 'تم تسجيل الدخول.' : 'راجع بريدك للتأكيد ثم سجل الدخول.';
        _password.clear();
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر التسجيل أو الدخول. تحقق من البيانات وتأكيد البريد.');
    } finally {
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
    AccountScreen.sessionChanges.removeListener(_refreshSession);
    _otp.dispose();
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
      Text(widget.gateway ? 'سجل الدخول باستخدام Google أو البريد الإلكتروني، أو أنشئ حساباً جديداً.' : 'يمكنك تسجيل الخروج من حسابك، ولا يتم رفع ملفاتك تلقائياً.'),
      const SizedBox(height: 16),
      if (_accessToken == null) ...[
        OutlinedButton.icon(
          onPressed: _busy ? null : _googleSignIn,
          icon: const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 24, fontWeight: FontWeight.bold)),
          label: const Text('المتابعة باستخدام Google'),
        ),
        const Center(child: Text('أو')),
        const SizedBox(height: 12),
      ],
      TextField(controller: _email, enabled: !_busy && _accessToken == null, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
      const SizedBox(height: 12),
      if (_accessToken == null) ...[
        FilledButton.icon(onPressed: _busy ? null : _sendOtp, icon: const Icon(Icons.email_outlined), label: const Text('إرسال رمز أو رابط الدخول بالبريد')),
        if (_otpEmail != null) ...[
          Text('رسالة الدخول إلى: ${_otpEmail!}'),
          TextField(controller: _otp, enabled: !_busy, keyboardType: TextInputType.number, autocorrect: false, decoration: const InputDecoration(labelText: 'رمز التحقق')),
          FilledButton(onPressed: _busy ? null : _verifyOtp, child: const Text('تحقق من الرمز')),
        ],
        if (widget.gateway)
          OutlinedButton.icon(onPressed: _busy ? null : () { AccountScreen.guestChanges.value = true; }, icon: const Icon(Icons.person_outline), label: const Text('الدخول كضيف - مونتاج محلي')),
        const Divider(),
      ],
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
).hasMatch(token)) {
      setState(() => _status = 'أدخل رمز التحقق الرقمي الوارد في بريدك.');
      return;
    }
    setState(() { _busy = true; _status = ''; });
    try {
      final result = await Supabase.instance.client.auth.verifyOTP(email: email, token: token, type: OtpType.email);
      if (mounted) setState(() {
        _status = result.session != null ? 'تم تسجيل الدخول.' : 'لم تكتمل المصادقة.';
        _otp.clear();
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'الرمز غير صحيح أو انتهت صلاحيته. اطلب رمزاً جديداً.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _busy = false;
  bool _showPassword = false;
  String _status = '';
  static String? _sessionToken;
  String? get _accessToken => _sessionToken;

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

  Future<void> _googleSignIn() async {
    if (_busy || _accessToken != null) return;
    setState(() { _busy = true; _status = ''; });
    try {
      final opened = await Supabase.instance.client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: 'com.wecut.app://login-callback',
        authScreenLaunchMode: LaunchMode.externalApplication,
        queryParams: {'prompt': 'select_account'},
      );
      if (mounted) setState(() => _status = opened
          ? 'أكمل تسجيل الدخول في المتصفح ثم عد إلى التطبيق.'
          : 'تعذر فتح المتصفح. حاول مرة أخرى.');
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر بدء تسجيل الدخول باستخدام Google.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      if (mounted) setState(() {
        _commands = [];
        _commandsLoaded = false;
        _password.clear();
        _status = 'تم تسجيل الخروج.';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر تسجيل الخروج. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _busy = false);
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
    try {
      final auth = Supabase.instance.client.auth;
      final result = signup
          ? await auth.signUp(email: email, password: password)
          : await auth.signInWithPassword(email: email, password: password);
      if (mounted) setState(() {
        _status = result.session != null ? 'تم تسجيل الدخول.' : 'راجع بريدك للتأكيد ثم سجل الدخول.';
        _password.clear();
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'تعذر التسجيل أو الدخول. تحقق من البيانات وتأكيد البريد.');
    } finally {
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
      Text(widget.gateway ? 'سجل الدخول باستخدام Google أو البريد الإلكتروني، أو أنشئ حساباً جديداً.' : 'يمكنك تسجيل الخروج من حسابك، ولا يتم رفع ملفاتك تلقائياً.'),
      const SizedBox(height: 16),
      if (_accessToken == null) ...[
        OutlinedButton.icon(
          onPressed: _busy ? null : _googleSignIn,
          icon: const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 24, fontWeight: FontWeight.bold)),
          label: const Text('المتابعة باستخدام Google'),
        ),
        const Center(child: Text('أو')),
        const SizedBox(height: 12),
      ],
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
