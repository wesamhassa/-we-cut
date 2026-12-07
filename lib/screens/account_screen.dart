import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  static const _base = 'https://nrzeexrnnrqqudxuphnt.supabase.co/auth/v1';
  static const _publishable = 'sb_publishable_hZsBUBrVYTD4MHHbxWFHww_IXbdaYYV';
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String _status = '';
  String? _accessToken;
  HttpClient? _client;

  Future<void> _authenticate(bool signup) async {
    final email = _email.text.trim();
    final password = _password.text;
    if (_busy) return;
    if (!email.contains('@') || password.length < 8) {
      setState(() => _status = 'أدخل بريداً صحيحاً وكلمة مرور من 8 أحرف على الأقل.');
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
        setState(() => _status = 'تعذر التسجيل أو الدخول. تحقق من البيانات وتأكيد البريد، أو حاول لاحقاً.');
        return;
      }
      final data = jsonDecode(utf8.decode(bytes));
      final token = data is Map ? data['access_token'] : null;
      if (!signup && (token is! String || token.isEmpty)) throw const FormatException();
      setState(() {
        _accessToken = token is String && token.isNotEmpty ? token : null;
        _status = _accessToken != null ? 'تم تسجيل الدخول لهذه الشاشة.' : 'إذا كان التسجيل متاحاً، راجع بريدك للتأكيد ثم سجل الدخول.';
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

  @override
  void dispose() {
    _client?.close(force: true);
    _accessToken = null;
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('حساب WE CUT')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text('التسجيل اختياري. جلسة الحساب مؤقتة لهذه الشاشة، ولا يتم رفع ملفاتك تلقائياً.'),
      TextField(controller: _email, enabled: !_busy && _accessToken == null, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
      TextField(controller: _password, enabled: !_busy && _accessToken == null, obscureText: true, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(labelText: 'كلمة المرور')),
      if (_accessToken == null) ...[
        FilledButton(onPressed: _busy ? null : () => _authenticate(false), child: const Text('تسجيل الدخول')),
        OutlinedButton(onPressed: _busy ? null : () => _authenticate(true), child: const Text('إنشاء حساب')),
      ] else
        OutlinedButton(onPressed: () => setState(() { _accessToken = null; _status = 'تم إنهاء الجلسة المحلية.'; }), child: const Text('إنهاء الجلسة المحلية')),
      if (_busy) const LinearProgressIndicator(),
      Text(_status),
    ]),
  );
}
