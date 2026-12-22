import 'dart:io';
import 'dart:convert';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'video_panel_screen.dart';
import 'audio_panel_screen.dart';
import '../services/ffmpeg_service.dart';
import '../services/media_intake_policy.dart';
import '../services/play_link_policy.dart';

class LinkDownloadScreen extends StatefulWidget {
  const LinkDownloadScreen({super.key, this.initialUrl});
  final String? initialUrl;
  @override
  State<LinkDownloadScreen> createState() => _LinkDownloadScreenState();
}
class _LinkDownloadScreenState extends State<LinkDownloadScreen> {
  final _url = TextEditingController();
  HttpClient? _client;
  YoutubeExplode? _youtube;
  bool _busy = false, _cancelled = false;
  double? _progress;
  File? _file;
  String _message = '';
  static const _limit = 2 * 1024 * 1024 * 1024;
  static const _googlePlay = bool.fromEnvironment('WE_CUT_GOOGLE_PLAY');
  bool _confirmedPermission = false;
  @override
  void initState() {
    super.initState();
    _url.text = widget.initialUrl ?? '';
  }
  @override
  void dispose() {
    _cancelled = true;
    _client?.close(force: true);
    _youtube?.close();
    _url.dispose();
    super.dispose();
  }
  Future<HttpClientResponse> _open(HttpClient client,Uri uri,{bool pinterestMedia=false})async{
    var target=SecureMediaUrl.validate(uri);
    for(var redirects=0;;redirects++){
      if(_cancelled)throw const HttpException('تم الإلغاء');
      if (_googlePlay) PlayLinkPolicy.requireDirectProvider(target);
      final request=await client.getUrl(target);
      request.followRedirects=false;
      request.headers.set(HttpHeaders.acceptHeader,'text/html,video/*,*/*');
      request.headers.set(HttpHeaders.userAgentHeader,'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36');
      request.headers.set(HttpHeaders.acceptEncodingHeader,'identity');
      if(pinterestMedia)request.headers.set(HttpHeaders.refererHeader,'https://www.pinterest.com/');
      final response=await request.close().timeout(const Duration(seconds:30));
      if(!SecureMediaUrl.isRedirect(response.statusCode))return response;
      final location=response.headers.value(HttpHeaders.locationHeader);
      await response.listen((_){}).cancel();
      target=SecureMediaUrl.redirect(target,location,redirects);
    }
  }
  bool _isFlow(Uri uri) => uri.scheme == 'https' &&
      uri.host.toLowerCase() == 'flow.google.com' &&
      uri.userInfo.isEmpty &&
      uri.pathSegments.length == 3 &&
      uri.pathSegments[0] == 'shared' &&
      uri.pathSegments[1] == 'video' &&
      RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(uri.pathSegments[2]);

  bool _isGoogleMedia(Uri uri) {
    final host = uri.host.toLowerCase();
    try { SecureMediaUrl.validate(uri); } catch (_) { return false; }
    return (host == 'storage.googleapis.com' ||
         host.endsWith('.googleusercontent.com') ||
         host.endsWith('.googlevideo.com') ||
         host == 'flow.google.com' ||
         host == 'labs.google');
  }

  Future<HttpClientResponse> _flowMedia(HttpClient client, Uri uri, HttpClientResponse response) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      if (_cancelled) throw const HttpException('تم الإلغاء');
      if (bytes.length + chunk.length > 8 * 1024 * 1024) {
        throw const FormatException('صفحة Google Flow كبيرة جدًا');
      }
      bytes.addAll(chunk);
    }
    final html = utf8.decode(bytes, allowMalformed: true)
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u003D', '=')
        .replaceAll(r'\u003F', '?')
        .replaceAll(r'\u003f', '?')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\u003A', ':')
        .replaceAll(r'\u003a', ':')
        .replaceAll('&amp;', '&');
    final urls = RegExp(r"""https://[^"'\s<>\\]+""", caseSensitive: false).allMatches(html);
    final candidates = <Uri>{};
    // Shared media URLs may be signed and have no filename extension.
    final extensionless = <Uri>{};
    for (final match in urls) {
      final candidate = Uri.tryParse(match.group(0)!);
      if (candidate == null || !_isGoogleMedia(candidate)) continue;
      if (candidate.path.toLowerCase().endsWith('.mp4') ||
          candidate.path.toLowerCase().endsWith('.webm')) {
        if (candidates.length < 16) candidates.add(candidate);
      } else {
        final host = candidate.host.toLowerCase();
        final path = candidate.path.toLowerCase();
        final query = candidate.query.toLowerCase();
        if (extensionless.length < 16 &&
            (host.endsWith('.googlevideo.com') ||
             (host == 'storage.googleapis.com' && candidate.query.isNotEmpty) ||
             path.contains('video') || query.contains('video%2f') ||
             query.contains('video/'))) {
          extensionless.add(candidate);
        }
      }
    }
    for (final candidate in {...candidates, ...extensionless}) {
      if (_cancelled) throw const HttpException('تم الإلغاء');
      try {
        var next = candidate;
        for (var hop = 0; hop < 5; hop++) {
          if (!_isGoogleMedia(next)) break;
          final req = await client.getUrl(next);
          req.followRedirects = false;
          req.headers.set(HttpHeaders.refererHeader, uri.toString());
          req.headers.set(HttpHeaders.acceptHeader, 'video/*');
          req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36');
          final res = await req.close().timeout(const Duration(seconds: 20));
          final mime = res.headers.contentType?.mimeType ?? '';
          if (res.statusCode == 200 && mime.startsWith('video/')) return res;
          final location = res.headers.value(HttpHeaders.locationHeader);
          // Abort rejected bodies rather than downloading them.
          final sub = res.listen((_) {});
          await sub.cancel();
          if (res.isRedirect && location != null) {
            next = next.resolve(location);
          } else {
            break;
          }
        }
      } catch (_) {
        if (_cancelled) rethrow;
      }
    }
    throw const FormatException('لم يظهر ملف فيديو عام متاح للتنزيل المباشر. تحقق من صلاحية رابط المشاركة وإذن التنزيل.');
  }

  Future<void> _download() async {
    if (_busy) return;
    final Uri uri;
    try{uri=SecureMediaUrl.validate(Uri.tryParse(_url.text.trim()));}catch(_) {
      setState(() => _message = 'أدخل رابط HTTPS للفيديو');
      return;
    }
    if (_googlePlay) {
      if (!_confirmedPermission) {
        setState(() => _message = 'أكد أولاً أن تنزيل الملف مسموح به رسميًا.');
        return;
      }
      try { PlayLinkPolicy.requireDirectProvider(uri); } on FormatException catch (e) {
        setState(() => _message = e.message);
        return;
      }
    }
    if (!_googlePlay && ['youtu.be', 'youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com'].contains(uri.host.toLowerCase())) {
      await _downloadYoutube(uri);
      return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    setState(() { _client = client; _busy = true; _cancelled = false; _progress = null; _message = ''; _file = null; });
    File? partial;
    IOSink? sink;
    try {
      var response=await _open(client,uri);
      final host=uri.host.toLowerCase();
      if (!_googlePlay && _isFlow(uri)) {
        if (response.statusCode == 200 &&
            ['text/html', 'application/xhtml+xml'].contains(response.headers.contentType?.mimeType)) {
          response = await _flowMedia(client, uri, response);
        } else if (response.statusCode != 200) {
          throw const FormatException('تعذر الوصول إلى رابط Google Flow. تحقق من صلاحية المشاركة وإذن الوصول.');
        }
      }
      if (!_googlePlay && (host == 'pin.it' || host == 'pinterest.com' || host.endsWith('.pinterest.com')) &&
          response.statusCode == 200 && (response.headers.contentType?.mimeType == 'text/html' || response.headers.contentType?.mimeType == 'application/xhtml+xml')) {
        final bytes = <int>[];
        await for (final chunk in response.timeout(const Duration(seconds: 30))) {
          if (_cancelled) throw const HttpException('تم الإلغاء');
          if (bytes.length + chunk.length > 8 * 1024 * 1024) {
            throw const FormatException('صفحة المشاركة كبيرة جدًا');
          }
          bytes.addAll(chunk);
        }
        final html = utf8.decode(bytes, allowMalformed: true)
            .replaceAll(r'\/', '/')
            .replaceAll(r'\u002F', '/')
            .replaceAll('&amp;', '&');
        final matches = RegExp(r'https://v[0-9]+[.]pinimg[.]com/[^"\s<>\\]+[.]mp4(?:[?][^"\s<>\\]*)?', caseSensitive: false).allMatches(html);
        Uri? media;
        for (final match in matches) {
          final candidate = Uri.tryParse(match.group(0)!);
          if (candidate != null && candidate.scheme == 'https' &&
              RegExp(r'^v[0-9]+[.]pinimg[.]com$').hasMatch(candidate.host) && candidate.userInfo.isEmpty) {
            media = candidate;
            break;
          }
        }
        if (media == null) throw const FormatException('لم يُعثر على فيديو عام قابل للتنزيل في صفحة Pinterest');
        response=await _open(client,media,pinterestMedia:true);
      }
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      const extensions = {'video/mp4':'mp4','video/webm':'webm','video/quicktime':'mov','video/x-matroska':'mkv','video/x-msvideo':'avi','video/3gpp':'3gp'};
      final ext = extensions[response.headers.contentType?.mimeType];
      if (ext == null) throw const FormatException('الرابط ليس ملف فيديو مباشرًا مدعومًا');
      final total = response.contentLength;
      if (total > _limit) throw const FormatException('الحد الأقصى 2 GB');
      final docs = await getApplicationDocumentsDirectory();
      final dir = await Directory('${docs.path}/WE_CUT/downloads').create(recursive: true);
      final target = File('${dir.path}/video_${DateTime.now().microsecondsSinceEpoch}.$ext');
      partial = File('${target.path}.part');
      sink = partial.openWrite();
      int received = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 45))) {
        if (_cancelled) throw const HttpException('تم الإلغاء');
        received += chunk.length;
        if (received > _limit) throw const FormatException('الحد الأقصى 2 GB');
        sink.add(chunk);
        await sink.flush();
        if (mounted) setState(() => _progress = total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : null);
      }
      await sink.close();
      sink = null;
      if (_cancelled || received == 0 || (total > 0 && total != received)) throw const HttpException('التحميل غير مكتمل');
      final checkedExt=await MediaIntakePolicy.inspect(partial,originalName:target.path,fallbackExtension:ext);
      if(!extensions.values.contains(checkedExt))throw const FormatException('الرد ليس حاوية فيديو مدعومة.');
      final saved = await partial.rename(target.path.substring(0,target.path.lastIndexOf('.')+1)+checkedExt);
      partial = null;
      if (mounted) setState(() { _file = saved; _message = 'تم التحميل'; });
    } catch (e) {
      if (mounted) setState(() => _message = _cancelled ? 'تم إلغاء التحميل' : 'تعذر التحميل: ${e is FormatException ? e.message : e is HttpException ? e.message : 'تحقق من الاتصال والرابط وحاول مرة أخرى'}');
    } finally {
      try { await sink?.close(); } catch (_) {}
      try { await partial?.delete(); } catch (_) {}
      client.close(force: true);
      _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }
  Future<void> _downloadYoutube(Uri uri) async {
    final yt = YoutubeExplode();
    setState(() {
      _youtube = yt;
      _busy = true;
      _cancelled = false;
      _progress = null;
      _file = null;
      _message = 'جار تحليل رابط يوتيوب';
    });
    File? partial;
    IOSink? sink;
    try {
      final id = uri.host == 'youtu.be'
          ? (uri.pathSegments.isEmpty ? '' : uri.pathSegments.first)
          : (uri.pathSegments.length >= 2 && uri.pathSegments.first == 'shorts'
              ? uri.pathSegments[1]
              : (uri.queryParameters['v'] ?? ''));
      if (id.length != 11 || RegExp(r'[^a-zA-Z0-9_-]').hasMatch(id)) {
        throw const FormatException('رابط يوتيوب غير صالح');
      }
      final manifest = await yt.videos.streams
          .getManifest(id)
          .timeout(const Duration(seconds: 60));
      final available = manifest.muxed
          .where((stream) => stream.container == StreamContainer.mp4)
          .toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));
      if (available.isEmpty) {
        throw const FormatException('لا توجد نسخة MP4 بصوت وصورة متاحة لهذا الفيديو');
      }
      final selected = available.first;
      final total = selected.size.totalBytes;
      if (total > _limit) throw const FormatException('الحد الأقصى 2 GB');
      final docs = await getApplicationDocumentsDirectory();
      final dir = await Directory('${docs.path}/WE_CUT/downloads').create(recursive: true);
      final target = File('${dir.path}/youtube_${DateTime.now().microsecondsSinceEpoch}.mp4');
      partial = File('${target.path}.part');
      sink = partial.openWrite();
      var received = 0;
      await for (final chunk in yt.videos.streams
          .get(selected)
          .timeout(const Duration(seconds: 45))) {
        if (_cancelled) throw const HttpException('تم الإلغاء');
        received += chunk.length;
        if (received > _limit) throw const FormatException('الحد الأقصى 2 GB');
        sink.add(chunk);
        await sink.flush();
        if (mounted) {
          setState(() => _progress = total > 0
              ? (received / total).clamp(0.0, 1.0).toDouble()
              : null);
        }
      }
      await sink.close();
      sink = null;
      if (_cancelled || received == 0 || (total > 0 && received != total)) {
        throw const HttpException('التحميل غير مكتمل');
      }
      final checked = await MediaIntakePolicy.inspect(partial,originalName:target.path,fallbackExtension:'mp4');
      if (checked != 'mp4') throw const FormatException('الملف ليس MP4 مدعومًا');
      final saved = await partial.rename(target.path);
      partial = null;
      if (mounted) setState(() { _file = saved; _message = 'تم تنزيل الفيديو'; });
    } catch (e) {
      if (mounted) {
        setState(() => _message = _cancelled
            ? 'تم إلغاء التحميل'
            : 'تعذر تحميل فيديو يوتيوب: ${e is FormatException ? e.message : "تأكد أن الفيديو عام وأن تنزيله مسموح، ثم حاول مجددًا"}');
      }
    } finally {
      try { await sink?.close(); } catch (_) {}
      try { await partial?.delete(); } catch (_) {}
      try { yt.close(); } catch (_) {}
      _youtube = null;
      if (mounted) setState(() => _busy = false);
    }
  }
  Future<void> _extract() async {
    final file = _file;
    if (file == null || _busy) return;
    setState(() { _busy = true; _message = 'جار استخراج الصوت'; });
    try {
      final audio = await FFmpegService.convertFormat(input: file.path, targetExt: 'mp3');
      if (mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => AudioPanelScreen(sharedPath: audio.path)));
    } catch (e) {
      if (mounted) setState(() => _message = 'تعذر استخراج الصوت: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('تحميل فيديو من رابط')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      const Text(_googlePlay ? 'استخدم رابط HTTPS مباشر لملف فيديو يتيح ناشره تنزيله رسميًا، أو استورد ملفًا من هاتفك بعد تنزيله بالطريقة الرسمية.' : 'استخدم رابط فيديو مباشر أو رابط مشاركة YouTube أو Pinterest أو Google Flow لفيديو لديك إذن بتنزيله.'),
      const SizedBox(height: 16),
      TextField(controller: _url, onChanged: (_) => setState(() => _confirmedPermission = false), enabled: !_busy, keyboardType: TextInputType.url, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'رابط الفيديو', border: OutlineInputBorder())),
      TextButton.icon(onPressed: _busy ? null : () async { final data = await Clipboard.getData(Clipboard.kTextPlain); if (mounted) setState(() { _url.text = data?.text ?? ''; _confirmedPermission = false; }); }, icon: const Icon(Icons.content_paste), label: const Text('لصق الرابط')),
      if (_googlePlay) CheckboxListTile(value: _confirmedPermission, onChanged: _busy ? null : (value) => setState(() => _confirmedPermission = value ?? false), title: const Text('لدي حق تنزيل هذا الملف باستخدام الرابط الرسمي المباشر.')),
      FilledButton.icon(onPressed: _busy || (_googlePlay && !_confirmedPermission) ? null : _download, icon: const Icon(Icons.download), label: const Text('تحميل بالجودة الأصلية')),
      if (_busy) ...[
        LinearProgressIndicator(value: _progress),
        if (_progress != null) Text('${(_progress! * 100).round()}%'),
        if (_client != null || _youtube != null) OutlinedButton(onPressed: () { _cancelled = true; _client?.close(force: true); _youtube?.close(); }, child: const Text('إلغاء التحميل')),
      ],
      Text(_message),
      if (_file != null && !_busy) ...[
        FilledButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => VideoPanelScreen(sharedPath: _file!.path))), icon: const Icon(Icons.play_circle_outline), label: const Text('معاينة وتحرير الفيديو')),
        OutlinedButton.icon(onPressed: _extract, icon: const Icon(Icons.audio_file), label: const Text('استخراج MP3 وتحريره')),
        OutlinedButton.icon(onPressed: () => Share.shareXFiles([XFile(_file!.path)]), icon: const Icon(Icons.share), label: const Text('مشاركة أو حفظ الفيديو')),
      ],
    ]),
  );
}
