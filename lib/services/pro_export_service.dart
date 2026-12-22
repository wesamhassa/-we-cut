import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'pro_export_plan.dart';
import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'render_performance_policy.dart';
import 'person_mask_bridge.dart';
import 'hybrid_export_bridge.dart';
import 'hybrid_export_policy.dart';
import 'mp4_layout.dart';
import 'brand_watermark.dart';

class ProExportMedia {
  const ProExportMedia(this.durationMs, this.hasVideo, this.hasAudio, this.bytes,
      {this.sourceEdge=0,this.sourceFps=0,this.sourceWidth=0,this.sourceHeight=0,this.directYuv420Watermark=false});
  final int durationMs, bytes, sourceEdge, sourceFps, sourceWidth, sourceHeight;
  final bool hasVideo, hasAudio, directYuv420Watermark;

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
    var edge=0, fps=0, sourceWidth=0, sourceHeight=0;
    var directYuv420=false;
    // Match the first video stream selected by the software export plan.
    for(final stream in streams) {
      if(stream.getType()!='video')continue;
      final width=stream.getWidth()??0, height=stream.getHeight()??0;
      if(width>0&&height>0){edge=math.max(width,height);sourceWidth=width;sourceHeight=height;}
      final properties=stream.getAllProperties();
      directYuv420=ProExportPlan.directWatermarkEligible(properties);
      final parts=(stream.getAverageFrameRate()??'').split('/');
      final numerator=double.tryParse(parts.first);
      final denominator=parts.length==2?double.tryParse(parts[1]):1.0;
      if(numerator!=null&&denominator!=null&&denominator>0){
        final rate=numerator/denominator;
        if(rate.isFinite&&rate>0)fps=rate.clamp(1.0,60.0).round();
      }
      break;
    }
    return ProExportMedia((seconds * 1000).round(),
        streams.any((s) => s.getType() == 'video'),
        streams.any((s) => s.getType() == 'audio'), await file.length(),
        sourceEdge:edge,sourceFps:fps,sourceWidth:sourceWidth,sourceHeight:sourceHeight,directYuv420Watermark:directYuv420);
  }
}

class ProExportCancelled implements Exception {
  const ProExportCancelled();
}

/// Each controller owns exactly one native session; never cancels other edits.
class ProExportJob {
  ProExportJob({this.allowHardware = true});
  final bool allowHardware;
  bool hardwareAttempted = false;
  bool optimizedWatermark = false;
  bool bypassedIdentityScale = false;
  int encoderThreadsUsed = 0;
  final Stopwatch _clock = Stopwatch();
  Duration get elapsed => _clock.elapsed;
  int? _sessionId;
  HybridExportBridge? _native;
  String engine = 'ffmpeg';
  bool _cancelled = false;
  bool _started = false;
  bool _finished = false;

  Future<void> cancel() async {
    if (_finished) return;
    _cancelled = true;
    final native = _native;
    if (native != null) await native.cancel();
    final id = _sessionId;
    if (id != null) await FFmpegKit.cancel(id);
  }

  Future<bool> _ensureFastStart(File output,RenderResourceGuard guard) async {
    if(await Mp4Layout.isFastStart(output))return true;
    final status=await PersonMaskBridge.deviceStatus();
    if(RenderPerformancePolicy.blocked(status,estimatedOutputBytes:await output.length())!=null)return false;
    guard.check();
    if(_cancelled)throw const ProExportCancelled();
    final remux=File('${output.path}.faststart.mp4');
    try {
      final done=Completer<FFmpegSession>();
      final session=await FFmpegKit.executeWithArgumentsAsync([
        '-y',...MediaIntakePolicy.inputOptions,'-i',output.path,
        '-map','0:v:0','-map','0:a:0?','-c','copy','-movflags','+faststart',remux.path
      ],(s){if(!done.isCompleted)done.complete(s);});
      _sessionId=session.getSessionId();
      if((_cancelled||guard.failure!=null)&&!done.isCompleted){
        try{await FFmpegKit.cancel(_sessionId!);}catch(_){}
      }
      final completed=await done.future;
      _sessionId=null;
      guard.check();
      if(_cancelled)throw const ProExportCancelled();
      if(!ReturnCode.isSuccess(await completed.getReturnCode())||!await remux.exists()||
          !await Mp4Layout.isFastStart(remux))return false;
      await output.delete();
      await remux.rename(output.path);
      return true;
    }finally{
      _sessionId=null;
      if(await remux.exists())await remux.delete();
    }
  }

  Future<File> run(File input, ProExportPlan plan, void Function(double) progress) async {
    if (_started) throw StateError('Export already started');
    _started = true;
    _clock.start();
    File? output;
    Directory? watermarkDir;
    File? watermarkFile;
    final guard=RenderResourceGuard(PersonMaskBridge.deviceStatus);
    try {
      plan.validate();
      if (_cancelled) throw const ProExportCancelled();
      await MediaIntakePolicy.inspect(input,maxFileBytes:null);
      final estimate=plan.estimatedMb;
      final policy=await guard.start(estimatedOutputBytes:estimate==null?null:(estimate*1000000).ceil(),onBlocked:(_){
        final native=_native;if(native!=null)unawaited(native.cancel());
        final id=_sessionId;if(id!=null)unawaited(FFmpegKit.cancel(id).catchError((Object _){}));
      });
      if (_cancelled) throw const ProExportCancelled();
      final docs = await getApplicationDocumentsDirectory();
      final directory = Directory(p.join(docs.path, 'WE_CUT', 'exports'));
      await directory.create(recursive: true);
      if (_cancelled) throw const ProExportCancelled();
      output = File(p.join(directory.path,
          'WE_CUT_${DateTime.now().microsecondsSinceEpoch}.${plan.format}'));
      if (plan.watermark) {
        final cache=await getTemporaryDirectory();
        watermarkDir=await cache.createTemp('wecut_brand_');
        watermarkFile=File(p.join(watermarkDir.path,'wecut.png'));
        await BrandWatermark.write(watermarkFile);
      }
      guard.check();
      if(_cancelled)throw const ProExportCancelled();
      var last = 0.0;
      if (allowHardware && HybridExportPolicy.eligible(plan,android:Platform.isAndroid)) {
        hardwareAttempted = true;
        final native=HybridExportBridge('export_${DateTime.now().microsecondsSinceEpoch}');
        _native=native;
        bool ok=false;
        try {
          ok=await native.run(input.path,output.path,plan,(value){
            if(!_cancelled&&!_finished&&guard.failure==null&&value>last){last=value;progress(value);}
          },watermarkPath:watermarkFile?.path);
        } finally { _native=null; }
        guard.check();
        if(_cancelled)throw const ProExportCancelled();
        if(ok){
          // Independently validate the completed native output before exposing it.
          try{
            ok=await _ensureFastStart(output,guard);
            if(ok){
              final result=await ProExportMedia.probe(output);
              ok=HybridExportPolicy.validOutput(plan,durationMs:result.durationMs,hasVideo:result.hasVideo,hasAudio:result.hasAudio);
            }
          }catch(_){ok=false;}
          guard.check();
          if(_cancelled)throw const ProExportCancelled();
          if(ok){
            engine='media3';
            _finished=true;
            progress(1.0);
            return output;
          }
        }
        // Only delete this job's explicitly generated output; never touch input.
        if(await output.exists())await output.delete();
      }
      // Reuse one source probe for implicit candidate bitrate and conservative
      // high-resolution SDR watermark optimization. Unknown metadata leaves
      // the established graph unchanged rather than risking color changes.
      ProExportMedia? calibration;
      final rateCalibration=H264EncoderPolicy.candidate&&plan.video&&plan.videoKbps==0&&
          !['avi','webm'].contains(plan.format);
      final checkWatermark=plan.watermark&&(plan.maxEdge==0||plan.maxEdge>=1920);
      final checkMemory=plan.video&&!policy.economy&&policy.constrainedHighResolutionMemory;
      if(rateCalibration||checkWatermark||checkMemory){
        if(rateCalibration){
          calibration=await ProExportMedia.probe(input);
        }else{
          try{calibration=await ProExportMedia.probe(input);}catch(_){}
        }
        guard.check();
        if(_cancelled)throw const ProExportCancelled();
      }
      optimizedWatermark=checkWatermark&&(calibration?.sourceEdge??0)>=1920&&
          (calibration?.directYuv420Watermark??false);
      bypassedIdentityScale=plan.canBypassIdentityScale(
          sourceWidth:calibration?.sourceWidth??0,sourceHeight:calibration?.sourceHeight??0,
          directYuv420Watermark:optimizedWatermark);
      encoderThreadsUsed=plan.video?policy.encoderThreadsFor(sourceEdge:calibration?.sourceEdge??0):policy.encoderThreads;
      final base=last;
      final completed = Completer<FFmpegSession>();
      final session = await FFmpegKit.executeWithArgumentsAsync(
        plan.arguments(input.path, output.path,encoderThreads:encoderThreadsUsed,watermarkPath:watermarkFile?.path,
            sourceEdge:calibration?.sourceEdge??0,sourceFps:calibration?.sourceFps??0,
            sourceWidth:calibration?.sourceWidth??0,sourceHeight:calibration?.sourceHeight??0,
            directYuv420Watermark:optimizedWatermark),
        (session) { if (!completed.isCompleted) completed.complete(session); },
        null,
        (stats) {
          if (_cancelled || _finished || guard.failure!=null) return;
          final value = HybridExportPolicy.fallbackProgress(base,stats.getTime() / plan.durationMs);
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
      if (!HybridExportPolicy.validSoftwareOutput(plan,durationMs:result.durationMs,
          hasVideo:result.hasVideo,hasAudio:result.hasAudio)) {
        throw Exception('الملف الناتج لا يطابق المسارات أو المدة المطلوبة.');
      }
      if (['mp4','mov','m4a'].contains(plan.format) && !await Mp4Layout.isFastStart(output)) {
        throw Exception('تعذر التحقق من تهيئة التشغيل السريع للملف.');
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
      if(watermarkDir!=null){try{await watermarkDir.delete(recursive:true);}catch(_){}}
      _clock.stop();
      guard.close();
      _finished = true;
      _sessionId = null;
    }
  }
}

/// Legacy editors retain a clean working result and brand only the
/// saved/shared copy. Other files, including audio, pass through unchanged.
class BrandedVideoPublication {
  static Future<File> prepare(File source,{bool requireVideoMark=false}) async {
    final sourceFormat=p.extension(source.path).toLowerCase().replaceFirst('.','');
    final supported=[...ProExportPlan.videoFormats,...ProExportPlan.legacyVideoFormats].contains(sourceFormat);
    if(!supported&&!requireVideoMark)return source;
    final media=await ProExportMedia.probe(source);
    if(!media.hasVideo){
      if(requireVideoMark)throw const FormatException('الملف لا يحتوي مسار فيديو.');
      return source;
    }
    final job=ProExportJob(allowHardware:false);
    return job.run(source,ProExportPlan(video:true,format:supported?sourceFormat:'mp4',durationMs:media.durationMs,
      hasAudio:media.hasAudio,crf:18,watermark:true,copyAudio:supported),(_){});
  }
}
