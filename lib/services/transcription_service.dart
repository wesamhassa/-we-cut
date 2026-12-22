import 'dart:convert';
import 'dart:io';

class TranscriptSegment {
  const TranscriptSegment(this.startMs, this.endMs, this.text);
  final int startMs, endMs;
  final String text;
}

class TranscriptionResult {
  const TranscriptionResult(this.text, this.segments);
  final String text;
  final List<TranscriptSegment> segments;

  factory TranscriptionResult.fromJson(dynamic data) {
    if (data is! Map || data['text'] is! String ||
        (data['text'] as String).trim().isEmpty) {
      throw const FormatException('Invalid transcription');
    }
    final raw = data['segments'];
    final segments = <TranscriptSegment>[];
    if (raw != null) {
      if (raw is! List) throw const FormatException('Invalid segments');
      var previousStart = -1;
      for (final item in raw) {
        if (item is! Map || item['start'] is! num || item['end'] is! num ||
            item['text'] is! String) throw const FormatException('Invalid segment');
        final start = item['start'] as num, end = item['end'] as num;
        final text = (item['text'] as String).trim();
        if (!start.isFinite || !end.isFinite || start < 0 ||
            end <= start || end > 86400 || text.isEmpty) {
          throw const FormatException('Invalid segment timing');
        }
        final a = (start * 1000).round(), b = (end * 1000).round();
        if (b <= a || a < previousStart) throw const FormatException('Invalid segment order');
        previousStart = a;
        segments.add(TranscriptSegment(a, b, text));
      }
    }
    return TranscriptionResult(data['text'] as String, List.unmodifiable(segments));
  }

  TranscriptionResult withSegments(List<TranscriptSegment> items) =>
      TranscriptionResult.fromJson({'text': items.map((x) => x.text).join(' '),
        'segments': items.map((x) => {'start': x.startMs / 1000, 'end': x.endMs / 1000, 'text': x.text}).toList()});

  TranscriptionResult shift(int milliseconds) => withSegments(segments.map((x) =>
      TranscriptSegment(x.startMs + milliseconds, x.endMs + milliseconds, x.text)).toList());

  TranscriptionResult splitSegment(int index, int splitMs, int wordIndex) {
    final cue = segments[index];
    final words = cue.text.trim().split(RegExp(r'\s+'));
    if (splitMs <= cue.startMs || splitMs >= cue.endMs ||
        wordIndex <= 0 || wordIndex >= words.length) {
      throw const FormatException('Invalid split');
    }
    final items = segments.toList();
    items.replaceRange(index, index + 1, [
      TranscriptSegment(cue.startMs, splitMs, words.take(wordIndex).join(' ')),
      TranscriptSegment(splitMs, cue.endMs, words.skip(wordIndex).join(' ')),
    ]);
    return withSegments(items);
  }

  TranscriptionResult mergeNext(int index) {
    if (index < 0 || index + 1 >= segments.length) throw const FormatException('No next cue');
    final a = segments[index], b = segments[index + 1];
    final items = segments.toList();
    items.replaceRange(index, index + 2, [
      TranscriptSegment(a.startMs, a.endMs > b.endMs ? a.endMs : b.endMs, a.text + ' ' + b.text),
    ]);
    return withSegments(items);
  }

  int activeSegmentAt(int ms) {
    for (var i = segments.length - 1; i >= 0; i--) {
      final cue = segments[i];
      if (cue.startMs <= ms && ms < cue.endMs) return i;
    }
    return -1;
  }

  static String timestamp(int ms, bool vtt) {
    String pad(int n, int width) => n.toString().padLeft(width, '0');
    return '${pad(ms ~/ 3600000, 2)}:${pad(ms ~/ 60000 % 60, 2)}:${pad(ms ~/ 1000 % 60, 2)}${vtt ? "." : ","}${pad(ms % 1000, 3)}';
  }

  String export(String format) {
    if (format == 'txt') return text;
    if (format != 'srt' && format != 'vtt') throw const FormatException('Invalid format');
    if (segments.isEmpty) throw const FormatException('No timings');
    final vtt = format == 'vtt';
    final output = StringBuffer(vtt ? 'WEBVTT\n\n' : '');
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (!vtt) output.writeln(i + 1);
      output.writeln('${timestamp(segment.startMs, vtt)} --> ${timestamp(segment.endMs, vtt)}');
      var cue = segment.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (vtt) cue = cue.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
      output.writeln(cue);
      output.writeln();
    }
    return output.toString();
  }
}

class TranscriptionService {
  static const maxAudioBytes = 100 * 1024 * 1024;
  static const maxResponseBytes = 2 * 1024 * 1024;
  static Future<TranscriptionResult> transcribe({
    required String endpoint, required String token, required File file,
    required void Function(double) onProgress,
    bool useOpenAI = false,
  }) async {
    final base = Uri.parse(endpoint);
    if (base.scheme != 'https' || base.host.isEmpty || base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment || token.isEmpty || token.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('Invalid secure endpoint or access token');
    }
    final uri = base.replace(path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/transcribe');
    final size = await file.length();
    if (size <= 0 || size > maxAudioBytes) throw const FormatException('Invalid audio size');
    final extension = file.path.split('.').last.toLowerCase();
    if (useOpenAI && (size > 25000000 || !['mp3','wav','m4a','ogg','flac','mp4','webm'].contains(extension))) {
      throw const FormatException('OpenAI audio must be a supported format and at most 25 MB');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.postUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.contentType = ContentType.binary;
      request.headers.set('X-Language', 'ar');
      if (useOpenAI) {
        request.headers.set('X-Transcription-Provider', 'openai');
        request.headers.set('X-Audio-Extension', extension);
      }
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
      return TranscriptionResult.fromJson(data);
    } finally { client.close(force: true); }
  }
}
