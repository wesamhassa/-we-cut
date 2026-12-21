import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'pro_export_plan.dart';
import 'media_intake_policy.dart';
import 'render_performance_policy.dart';
import 'person_mask_bridge.dart';

class ProExportMedia {
  const ProExportMedia(this.durationMs, this.hasVideo, this.hasAudio, this.bytes);
  final int durationMs, bytes;
  final bool hasVideo, hasAudio;

  static Future<ProExportMedia> probe(File file) async {
    if (!await file.exists() || await file.length() == 0) {
      throw Exception('الملف المصدر غير متاح أو فارغ.');
    }
    await MediaIntakePolicy.inspect(file,maxFileBytes:null);
    final session = await FFprobeKit.getMediaInformation(file.path);
    final info = session.getMediaInformation();
    final seconds = double.tryParse(info?.getDuration() ?? '');
    if (info == null || seconds == null || !seconds.isFinite || seconds <= 0) {
      throw Exception('تعذر قراءة مدة الملف.');
    }
    final streams = info.getStreams();
    return ProExportMedia((seconds * 1000).round(),
        streams.any((s) => s.getType() == 'video'),
        streams.any((s) => s.getType() == 'audio'), await file.length());
  }
}

class ProExportCancelled implements Exception {
  const ProExportCancelled();
}

/// Each controller owns exactly one native session; never cancels other edits.
class ProExportJob {
  int? _sessionId;
  bool _cancelled = false;
  bool _started = false;
  bool _finished = false;

  Future<void> cancel() async {
    if (_finished) return;
    _cancelled = true;
    final id = _sessionId;
    if (id != null) await FFmpegKit.cancel(id);
  }

  Future<File> run(File input, ProExportPlan plan, void Function(double) progress) async {
    if (_started) throw StateError('Export already started');
    _started = true;
    File? output;
    final guard=RenderResourceGuard(PersonMaskBridge.deviceStatus);
    try {
      plan.validate();
      final estimate=plan.estimatedMb;
      final policy=await guard.start(estimatedOutputBytes:estimate==null?null:(estimate*1000000).ceil(),onBlocked:(_){
        final id=_sessionId;if(id!=null)unawaited(FFmpegKit.cancel(id).catchError((Object _){}));
      });
      if (_cancelled) throw const ProExportCancelled();
      final docs = await getApplicationDocumentsDirectory();
      final directory = Directory(p.join(docs.path, 'WE_CUT', 'exports'));
      await directory.create(recursive: true);
      if (_cancelled) throw const ProExportCancelled();
      output = File(p.join(directory.path,
          'WE_CUT_${DateTime.now().microsecondsSinceEpoch}.${plan.format}'));
      final completed = Completer<FFmpegSession>();
      var last = 0.0;
      final session = await FFmpegKit.executeWithArgumentsAsync(
        plan.arguments(input.path, output.path,encoderThreads:policy.encoderThreads),
        (session) { if (!completed.isCompleted) completed.complete(session); },
        null,
        (stats) {
          if (_cancelled || _finished || guard.failure!=null) return;
          final value = (stats.getTime() / plan.durationMs).clamp(0.0, 0.99).toDouble();
          if (value > last) { last = value; progress(value); }
        },
      );
      _sessionId = session.getSessionId();
      if ((_cancelled || guard.failure!=null) && !completed.isCompleted) {
        try { await FFmpegKit.cancel(_sessionId!); } catch (_) {
          // Still await native completion before cleaning the output.
        }
      }
      final finished = await completed.future;
      _sessionId = null;
      guard.check();
      final code = await finished.getReturnCode();
      if (_cancelled || ReturnCode.isCancel(code)) throw const ProExportCancelled();
      if (!ReturnCode.isSuccess(code)) {
        final log = await finished.getLogsAsString() ?? '';
        throw Exception('تعذر التصدير: ${log.length > 500 ? log.substring(log.length - 500) : log}');
      }
      // Media validation precedes exposing a successful output.
      final result = await ProExportMedia.probe(output);
      if (plan.video ? !result.hasVideo : !result.hasAudio) {
        throw Exception('الملف الناتج لا يحتوي على المسار المطلوب.');
      }
      guard.check();
      if (_cancelled) throw const ProExportCancelled();
      _finished = true;
      progress(1.0);
      return output;
    } catch (_) {
      if (output != null) {
        try { if (await output.exists()) await output.delete(); } catch (_) {}
      }
      rethrow;
    } finally {
      guard.close();
      _finished = true;
      _sessionId = null;
    }
  }
}
