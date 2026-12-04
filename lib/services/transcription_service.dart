import 'dart:convert';
import 'dart:io';

class TranscriptionService {
  static const maxAudioBytes = 100 * 1024 * 1024;
  static const maxResponseBytes = 2 * 1024 * 1024;
  static Future<String> transcribe({
    required String endpoint, required String token, required File file,
    required void Function(double) onProgress,
  }) async {
    final base = Uri.parse(endpoint);
    if (base.scheme != 'https' || base.host.isEmpty || base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment || token.isEmpty || token.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('Invalid secure endpoint or access token');
    }
    final uri = base.replace(path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/transcribe');
    final size = await file.length();
    if (size <= 0 || size > maxAudioBytes) throw const FormatException('Invalid audio size');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.contentType = ContentType.binary;
      request.headers.set('X-Language', 'ar');
      request.contentLength = size;
      var sent = 0;
      await request.addStream(file.openRead().map((chunk) {
        sent += chunk.length;
        onProgress((sent / size).clamp(0.0, 1.0).toDouble());
        return chunk;
      })).timeout(const Duration(minutes: 10));
      final response = await request.close().timeout(const Duration(minutes: 45));
      if (response.statusCode != 200) throw HttpException('Transcription failed: ${response.statusCode}');
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        if (bytes.length + chunk.length > maxResponseBytes) throw const FormatException('Response too large');
        bytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map || data['text'] is! String || (data['text'] as String).trim().isEmpty) throw const FormatException('Invalid transcription');
      return data['text'] as String;
    } finally { client.close(force: true); }
  }
}
