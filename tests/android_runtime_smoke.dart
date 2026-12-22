import 'dart:async';
import 'android_encode_benchmark.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../lib/services/native_notice_evidence.dart';
import 'package:path_provider/path_provider.dart';
import '../lib/main.dart' as app;
import '../lib/screens/professional_export_screen.dart';
import '../lib/services/ffmpeg_service.dart';
import '../lib/services/h264_encoder_policy.dart';
import '../lib/services/pro_export_plan.dart';
import '../lib/services/pro_export_service.dart';

/// Android-only QA entrypoint. Not referenced by the production app.
Future<void> main() async {
  await app.startLocalQa();
  unawaited(_check());
}

void require(bool ok,String description) {
  if (!ok) throw StateError(description);
}

Future<void> ffmpeg(List<String> args) async {
  final session=await FFmpegKit.executeWithArguments(['-v','error','-y',...args]);
  if(!ReturnCode.isSuccess(await session.getReturnCode())) {
    throw StateError('Native FFmpeg failed: ${await session.getLogsAsString()}');
  }
}

Future<int> ink(File video,Directory dir,int width,int height,double seconds,
    {required bool branded, bool cornerOnly=true,double? minAspect}) async {
  final frame=File('${dir.path}/frame.gray');
  try {
    await ffmpeg(['-ss','$seconds','-i',video.path,'-frames:v','1','-f','rawvideo','-pix_fmt','gray',frame.path]);
    final bytes=await frame.readAsBytes();
    require(bytes.length==width*height,'Decoded frame dimensions do not match');
    var corner=0,elsewhere=0,minX=width,maxX=0,minY=height,maxY=0;
    for(var y=0;y<height;y++) {
      for(var x=0;x<width;x++) {
        if(bytes[y*width+x]<=100) continue;
        if(x<minX)minX=x;if(x>maxX)maxX=x;if(y<minY)minY=y;if(y>maxY)maxY=y;
        if(x>width*.72 && y>height*.65) {corner++;} else {elsewhere++;}
      }
    }
    if(branded) {
      require(cornerOnly ? corner>10 && elsewhere==0 : corner+elsewhere>10,'Expected visible overlay missing or misplaced');
    } else {
      require(corner+elsewhere==0,'Clean result unexpectedly contains bright pixels');
    }
    if(minAspect!=null)require(maxX>minX&&maxY>minY&&
      (maxX-minX+1)/(maxY-minY+1)>=minAspect,'Text overlay aspect ratio distorted');
    return corner+elsewhere;
  } finally {
    if(await frame.exists())await frame.delete();
  }
}

Future<void> _check() async {
  try {
    await Future<void>.delayed(const Duration(seconds:3));
    debugPrint('WE_CUT_QA_HOME_READY');
    await Future<void>.delayed(const Duration(seconds:12));
    final docs=await getApplicationDocumentsDirectory();
    final dir=Directory('${docs.path}/WE_CUT/qa');
    await dir.create(recursive:true);
    final rows=<Map<String,Object?>>[];
    File? landscape;
    File? portrait;
    File? sampleOutput;
    for(final dimensions in [[1280,720],[720,1280]]) {
      final w=dimensions[0],h=dimensions[1];
      final targetW=w>h?854:480,targetH=w>h?480:854;
      final source=File('${dir.path}/source_$w.mp4');
      await ffmpeg(['-f','lavfi','-i','color=black:s=${w}x$h:r=25:d=2.4',
        '-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=2.4',
        if(H264EncoderPolicy.candidate)...H264EncoderPolicy.arguments(crf:18,maxEdge:w>h?w:h,fps:25)else...['-c:v','libx264'],'-pix_fmt','yuv420p','-c:a','aac','-threads','2',source.path]);
      final hash=sha256.convert(await source.readAsBytes());
      final media=await ProExportMedia.probe(source);
      require(media.hasAudio&&media.hasVideo,'Synthetic fixture tracks');
      if(w<h)portrait=source;
      if(w>h) {
        landscape=source;
        runApp(app.WeCutApp(key:const ValueKey('qa_export'),home:ProfessionalExportScreen(source:source,video:true)));
        await Future<void>.delayed(const Duration(seconds:4));
        debugPrint('WE_CUT_QA_EXPORT_READY');
        await Future<void>.delayed(const Duration(seconds:12));
      }
      for(final acceleration in [false,true]) {
        final job=ProExportJob(allowHardware:acceleration);
        var last=0.0;
        final out=await job.run(source,ProExportPlan(video:true,format:'mp4',durationMs:media.durationMs,
          hasAudio:true,videoKbps:2500,maxEdge:854,watermark:true),(progress) {
          require(progress>=last && progress<=1,'Invalid export progress');
          last=progress;
        });
        final actual=await ProExportMedia.probe(out);
        require(actual.hasAudio&&actual.hasVideo&&last==1,'Successful output missing tracks or progress');
        final samples=<int>[];
        for(final t in [.2,1.1,2.05]) {
          samples.add(await ink(out,dir,targetW,targetH,t,branded:true));
        }
        require(sha256.convert(await source.readAsBytes()).toString()==hash.toString(),'Original source changed');
        rows.add({'case':'mark_${w}x$h','auto':acceleration,'engine':job.engine,
          'hardware_attempted':job.hardwareAttempted,'elapsed_ms':job.elapsed.inMilliseconds,
          'bytes':actual.bytes,'duration_ms':actual.durationMs,'watermark_ink':samples});
        if(w>h&&!acceleration)sampleOutput=out;
      }
    }
    final source=landscape!;
    final media=await ProExportMedia.probe(source);
    final clean=await ProExportJob(allowHardware:false).run(source,ProExportPlan(video:true,format:'mp4',
      durationMs:media.durationMs,hasAudio:true,maxEdge:854),(_){});
    await ink(clean,dir,854,480,.75,branded:false);

    final cancelled=ProExportJob(allowHardware:false);
    await cancelled.cancel();
    var cancellationVerified=false;
    try {
      await cancelled.run(source,ProExportPlan(video:true,format:'mp4',
        durationMs:media.durationMs,hasAudio:true),(_){});
    } on ProExportCancelled {cancellationVerified=true;}
    require(cancellationVerified,'Pre-cancelled export unexpectedly completed');
    final arabic=await FFmpegService.addTextToVideo(input:source.path,text:'بسم الله الرحمن الرحيم',
      fontSize:78,bottomPosition:false);
    await ink(arabic,dir,1280,720,.8,branded:true,cornerOnly:false,minAspect:2.3);
    final portraitArabic=await FFmpegService.addTextToVideo(input:portrait!.path,text:'بسم الله الرحمن الرحيم',
      fontSize:78,bottomPosition:false);
    await ink(portraitArabic,dir,720,1280,.8,branded:true,cornerOnly:false,minAspect:2.3);
    await ffmpeg(['-ss','0.8','-i',arabic.path,'-frames:v','1','${dir.path}/arabic-frame.png']);
    await ffmpeg(['-ss','0.8','-i',sampleOutput!.path,'-frames:v','1','${dir.path}/watermark-frame.png']);
    final nativeNotice=await NativeNoticeEvidence.load();
    final count=nativeNotice?.entries.length??0;
    require(H264EncoderPolicy.candidate?count==72:count==0,'Unexpected bundled native notice count');
    final licenseEntries=await LicenseRegistry.licenses.where(
      (entry)=>entry.packages.contains(NativeNoticeEvidence.packageLabel)).toList();
    require(licenseEntries.length==count+1,'Native notices missing from app license registry');
    final benchmarks=await runEncodeBenchmark(dir,ffmpeg);
    final hybridBenchmarks=await runHybridRouteBenchmark(dir,ffmpeg);
    final highResolution=await runHighResolutionBenchmark(dir,ffmpeg);
    await File('${dir.path}/report.json').writeAsString(const JsonEncoder.withIndent('  ').convert({
      'status':'passed','encoder':H264EncoderPolicy.name,'native_notice_count':count,'native_notice_registry':true,'environment':'Android runtime; emulator timings are not physical-device benchmarks',
      'exports':rows,'benchmarks':benchmarks,'hybrid_benchmarks':hybridBenchmarks,'high_resolution':highResolution,'clean_output':true,'pre_cancellation':true,'arabic_text_overlay':true,'arabic_text_aspect':true,'source_unchanged':true
    }),flush:true);
    debugPrint('WE_CUT_QA_PASS');
  } catch(error,stack) {
    debugPrint('WE_CUT_QA_FAIL: $error');
    debugPrint('$stack');
  }
}
