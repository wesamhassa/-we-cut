import 'dart:async';
import 'android_encode_benchmark.dart';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../lib/services/effects_plan.dart';
import '../lib/services/h264_encoder_policy.dart';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/person_isolation_plan.dart';
import '../lib/services/pro_export_plan.dart';
import '../lib/services/pro_export_service.dart';
import '../lib/services/smart_edit_plan.dart';

void main() {
  stage('flutter_initialization');
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home:Scaffold(body:Center(child:Text('WE CUT candidate QA')))));
  unawaited(checkCandidate());
}
void require(bool value,String description) {
  if(!value)throw StateError(description);
}
final _stageClock=Stopwatch()..start();
int _stageNumber=0;
String? _previousStage;
void stage(String label) {
  final prior=_previousStage;
  if(prior!=null) {
    print('WE_CUT_CANDIDATE_STAGE_DONE $_stageNumber $prior ${_stageClock.elapsedMilliseconds}ms');
  }
  _previousStage=label;
  _stageClock.reset();
  print('WE_CUT_CANDIDATE_STAGE ${++_stageNumber} $label');
}
String fileName(String path) => path.split('/').last;
Future<ProExportMedia> qaProbe(File file) {
  stage('probe_${fileName(file.path)}');
  return ProExportMedia.probe(file);
}
Future<File> qaExport(ProExportJob job,File src,ProExportPlan plan,void Function(double) progress) {
  stage('export_${plan.format}_${plan.videoKbps}kbps_mark_${plan.watermark}');
  return job.run(src,plan,progress);
}
Future<void> ff(List<String> args,{bool diagnostic=false}) async {
  final command=List<String>.of(args);
  // Null muxer writes no bytes; avoid the Android process stdout entirely.
  if(command.isNotEmpty&&command.last=='-'&&command.contains('null')) {
    command[command.length-1]='/dev/null';
  }
  final output=fileName(command.last);
  final inputAt=command.indexOf('-i');
  final input=inputAt>=0&&inputAt+1<command.length?fileName(command[inputAt+1]):'none';
  stage('native_${output}_from_$input');
  final FFmpegSession session;
  if(diagnostic) {
    // Retain native progress/short log messages for the isolated smart graph.
    // The runner watchdog kills only the QA process if this still stalls.
    final done=Completer<FFmpegSession>();
    final throttle=Stopwatch()..start();
    await FFmpegKit.executeWithArgumentsAsync(
      ['-nostdin','-v','info','-y',...command],
      (s){if(!done.isCompleted)done.complete(s);},
      (log){
        final message=(log.getMessage()??'').trim();
        if(message.isNotEmpty)print('WE_CUT_SMART_NATIVE $message');
      },
      (stats){
        if(throttle.elapsedMilliseconds>=1000){
          print('WE_CUT_SMART_PROGRESS ms=${stats.getTime()}');
          throttle.reset();
        }
      });
    session=await done.future;
  } else {
    session=await FFmpegKit.executeWithArguments(['-nostdin','-v','error','-y',...command]);
  }
  if(!ReturnCode.isSuccess(await session.getReturnCode())) {
    throw StateError('Native FFmpeg failed: ${await session.getLogsAsString()}');
  }
}

Future<void> checkCandidate() async {
  Directory? cleanup;
  try {
    stage('candidate_setup');
    require(H264EncoderPolicy.candidate,'Candidate build flag missing');
    stage('native_version_evidence');
    final nativeVersion=((await FFmpegKitConfig.getFFmpegVersion())??'').trim();
    print('WE_CUT_NATIVE_FFMPEG_VERSION $nativeVersion');
    final root=await getApplicationDocumentsDirectory();
    final dir=await Directory(root.path).createTemp('candidate_');
    cleanup=dir;
    final src=File('${dir.path}/reference.mkv');
    // Native FFV1 supplies a lossless motion reference, without relying on x264.
    await ff(['-f','lavfi','-i','testsrc2=s=640x360:r=30:d=2',
      '-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=2',
      '-c:v','ffv1','-pix_fmt','yuv420p','-c:a','aac','-threads','2','-shortest',src.path]);
    final hash=sha256.convert(await src.readAsBytes()).toString();
    final media=await qaProbe(src);
    require(media.hasVideo&&media.hasAudio,'Reference streams');
    final rows=<Map<String,Object>>[];
    for(final kbps in [1000,2500]) {
      final job=ProExportJob(allowHardware:false);
      final output=await qaExport(job,src,ProExportPlan(video:true,format:'mp4',durationMs:media.durationMs,
        hasAudio:true,maxEdge:0,fps:30,videoKbps:kbps),(_){});
      final result=await qaProbe(output);
      require(result.hasVideo&&result.hasAudio&&
        (result.durationMs-media.durationMs).abs()<120,'Candidate export streams/duration');
      final stats=File('${dir.path}/ssim_$kbps.txt');
      await ff(['-i',src.path,'-i',output.path,'-lavfi',
        '[0:v]settb=1/30,setpts=N[ref];[1:v]settb=1/30,setpts=N[enc];[ref][enc]ssim=stats_file=${stats.path}:shortest=1','-an','-f','null','-']);
      final values=RegExp(r'All:([0-9.]+)').allMatches(await stats.readAsString())
        .map((match)=>double.parse(match.group(1)!)).toList();
      require(values.length>=59&&values.length<=61,'Expected 60 compared frames');
      final score=values.reduce((a,b)=>a+b)/values.length;
      require(score>=.90,'Low similarity at $kbps kbps: $score');
      final pcm=File('${dir.path}/audio_$kbps.pcm');
      await ff(['-i',output.path,'-map','0:a:0','-ac','1','-ar','48000','-f','s16le',pcm.path]);
      final samples=(await pcm.length())~/2;
      require((samples-96000).abs()<4800,'Unexpected decoded audio duration');
      rows.add({'kbps':kbps,'ssim':score,'frames':values.length,'samples':samples,
        'bytes':result.bytes,'elapsed_ms':job.elapsed.inMilliseconds});
      await output.delete();
    }

    // Real implicit-quality export: do not target 1080p rates for a 360p source.
    require(media.sourceEdge==640&&media.sourceFps==30,'Source calibration metadata');
    final implicitJob=ProExportJob(allowHardware:false);
    final implicitOutput=await qaExport(implicitJob,src,ProExportPlan(video:true,format:'mp4',
      durationMs:media.durationMs,hasAudio:true,maxEdge:854,crf:23),(_){});
    final implicitStats=File('${dir.path}/ssim_implicit.txt');
    await ff(['-i',src.path,'-i',implicitOutput.path,'-lavfi',
      '[0:v]settb=1/30,setpts=N[ref];[1:v]settb=1/30,setpts=N[enc];[ref][enc]ssim=stats_file=${implicitStats.path}:shortest=1','-an','-f','null','-']);
    final implicitValues=RegExp(r'All:([0-9.]+)').allMatches(await implicitStats.readAsString())
      .map((match)=>double.parse(match.group(1)!)).toList();
    require(implicitValues.length>=59&&implicitValues.length<=61,'Implicit quality frame count');
    final implicitScore=implicitValues.reduce((a,b)=>a+b)/implicitValues.length;
    require(implicitScore>=.90,'Calibrated quality below threshold: $implicitScore');
    final implicitReport={'target_kbps':H264EncoderPolicy.candidateKbps(crf:23,maxEdge:854,
      sourceEdge:media.sourceEdge,sourceFps:media.sourceFps),'ssim':implicitScore,
      'frames':implicitValues.length,'bytes':await implicitOutput.length(),'elapsed_ms':implicitJob.elapsed.inMilliseconds};
    await implicitOutput.delete();

    // Check every supported video/audio container with real native encoders.
    final formats=<Map<String,Object>>[];
    for(final format in ['mov','mkv','avi','webm','mp3','m4a','wav','flac']) {
      final video=['mov','mkv','avi','webm'].contains(format);
      final job=ProExportJob(allowHardware:false);
      final output=await qaExport(job,src,ProExportPlan(video:video,format:format,
        durationMs:media.durationMs,hasAudio:true,maxEdge:video?854:0),(_){});
      try {
        final info=await qaProbe(output);
        require(info.hasVideo==video&&info.hasAudio,'Unexpected stream layout in $format');
        require((info.durationMs-media.durationMs).abs()<250,'Unexpected duration in $format');
        // Decode all audio and video to a sink, not just container headers.
        await ff(['-i',output.path,'-f','null','-']);
        formats.add({'format':format,'bytes':info.bytes,'elapsed_ms':job.elapsed.inMilliseconds});
      } finally {if(await output.exists())await output.delete();}
    }
    final benchmarks=await runEncodeBenchmark(dir,ff,onStage:stage);
    print('WE_CUT_CANDIDATE_QUALITY ${jsonEncode({'native_ffmpeg_version':nativeVersion,'exports':rows,'implicit_quality':implicitReport,'formats':formats,'benchmarks':benchmarks})}');

    // Exercise the migrated effect graph, transition graph and proxy output.
    final effect=File('${dir.path}/effect.mp4');
    await ff(VideoEffectPlan(source:src.path,sourceMs:2000,previewStartMs:0,
      previewLengthMs:1000,steps:[const VideoEffectStep(VideoEffectKind.monochrome,strength:100)])
      .arguments(effect.path));
    final transition=File('${dir.path}/transition.mp4');
    await ff(TransitionPlan(clips:[TransitionClip(src.path,60,true),TransitionClip(src.path,60,true)],
      transitions:[const TransitionSpec(TransitionKind.fade,durationMs:500)],width:640,height:360)
      .arguments(transition.path));
    final proxy=File('${dir.path}/proxy.mp4');
    await ff(TimelineProxyRequest(src.path,0,30,640).arguments(proxy.path));
    for(final item in [effect,transition,proxy]) {
      require((await qaProbe(item)).hasVideo,'Missing candidate graph output');
    }
    require((await qaProbe(transition)).hasAudio,'Transition audio missing');
    require(!(await qaProbe(proxy)).hasAudio,'Proxy unexpectedly has audio');

    final layer=File('${dir.path}/layer.mp4');
    await ff(LayerRenderPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),
      baseHasAudio:true,keepBaseAudio:true,visuals:[VisualLayer(source:src.path,isVideo:true,
        sourceDurationMs:2000,startMs:200,endMs:1200,from:const LayerTransform(.1,.1,.35),to:const LayerTransform(.7,.7,.35))],
      audio:[]).arguments(layer.path));
    final timeline=File('${dir.path}/timeline.mp4');
    final project=TimelineProject(clips:[
      TimelineClip(id:'first',file:src.path,label:'A',track:TimelineTrack.video,sourceFrames:60,inFrame:0,outFrame:30,hasAudio:true),
      TimelineClip(id:'second',file:src.path,label:'B',track:TimelineTrack.video,sourceFrames:60,inFrame:30,outFrame:60,hasAudio:true,
        effect:VideoEffectKind.warm,transition:TransitionKind.fade,transitionFrames:9),
    ]);
    await ff(TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(640,360)).arguments(timeline.path));
    for(final output in [layer,timeline]){
      final info=await qaProbe(output);
      require(info.hasVideo&&info.hasAudio,'Candidate layer/timeline missing tracks');
      await ff(['-i',output.path,'-f','null','-']);
    }

    // Verify the actual branded export through OpenH264, not just PNG generation.
    final black=File('${dir.path}/black.mkv');
    await ff(['-f','lavfi','-i','color=black:s=640x360:r=30:d=1','-c:v','ffv1','-pix_fmt','yuv420p',black.path]);
    final branded=await qaExport(ProExportJob(allowHardware:false),black,ProExportPlan(video:true,format:'mp4',
      durationMs:1000,hasAudio:false,videoKbps:1000,watermark:true),(_){});
    try {
      final mark=File('${dir.path}/mark.gray');
      await ff(['-ss','0.5','-i',branded.path,'-frames:v','1','-pix_fmt','gray','-f','rawvideo',mark.path]);
      final pixels=await mark.readAsBytes();
      require(pixels.length==640*360,'Branded frame dimensions');
      var corner=0,elsewhere=0;
      for(var i=0;i<pixels.length;i++){
        if(pixels[i]<=100)continue;
        if(i%640>640*.72&&i~/640>360*.65){corner++;}else{elsewhere++;}
      }
      require(corner>10&&elsewhere==0,'Candidate WE CUT mark missing or misplaced');
    } finally {if(await branded.exists())await branded.delete();}

    // All 256 grayscale values must survive lossless model-mask archiving.
    stage('prepare_grayscale_masks');
    final plan=PersonIsolationPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),
      hasAudio:true,startMs:0,durationMs:1000);
    final batch=plan.batches.single;
    final raw=File('${dir.path}/mask.gray');
    final length=plan.maskBytesFor(batch);
    await raw.writeAsBytes(List<int>.generate(length,(i)=>(i*31+i~/257)%256));
    final archive=File('${dir.path}/${batch.fileName}');
    final decoded=File('${dir.path}/decoded.gray');
    await ff(plan.maskCompressionArguments(batch,raw.path,archive.path));
    await ff(['-i',archive.path,'-map','0:v:0','-pix_fmt','gray','-f','rawvideo',decoded.path]);
    require(await decoded.length()==length&&
      sha256.convert(await decoded.readAsBytes())==sha256.convert(await raw.readAsBytes()),'Lossless FFV1 mask mismatch');
    final manifest=File('${dir.path}/masks.ffconcat');
    await manifest.writeAsString(plan.maskManifest());
    final composite=File('${dir.path}/person.mp4');
    await ff(plan.arguments(manifest.path,composite.path,compressed:true));
    final compositeInfo=await qaProbe(composite);
    require(compositeInfo.hasVideo&&compositeInfo.hasAudio&&(compositeInfo.durationMs-1000).abs()<150,'Candidate mask composite streams/duration');
    print('WE_CUT_CANDIDATE_PARTIAL ${jsonEncode({'exports':rows,'implicit_quality':implicitReport,'formats':formats,'benchmarks':benchmarks,'effect':true,'transition':true,'proxy':true,'layers':true,'timeline':true,'watermark':true,'lossless_mask':true,'person_composite':true})}');
    // A smart-filter stall must identify the individual graph and must not
    // hide the independently verified timeline, mask and watermark stages.
    final smartCases=<String,SmartEditPlan>{
      'balance':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,balance:.1),
      'denoise_silent':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:false,denoise:.2),
      'denoise_audio':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,denoise:.2),
      'sharpen':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,sharpness:.2),
      'combined':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,denoise:.2,sharpness:.2,balance:.1),
      'stabilize_deflicker':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,stabilize:true,deflicker:true),
      'chroma':SmartEditPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),hasAudio:true,keyScreen:KeyScreen.green),
    };
    for(final entry in smartCases.entries){
      final output=File('${dir.path}/smart_${entry.key}.mp4');
      await ff(entry.value.arguments(output.path,encoderThreads:1),diagnostic:true);
      final actual=await qaProbe(output);
      require(actual.hasVideo&&actual.hasAudio==entry.value.hasAudio&&
        (actual.durationMs-2000).abs()<150,'Smart ${entry.key} duration/tracks');
      await ff(['-i',output.path,'-f','null','-']);
      print('WE_CUT_SMART_CHECK ${entry.key} passed');
    }
    require(sha256.convert(await src.readAsBytes()).toString()==hash,'Original source changed');
    stage('validate_final_report');
    require(RegExp(r'^n?8\.1\.3(?:$|[-+ ])').hasMatch(nativeVersion),'Native FFmpeg version differs from AAR source notice: $nativeVersion');
    print('WE_CUT_CANDIDATE_REPORT ${jsonEncode({'native_ffmpeg_version':nativeVersion,'exports':rows,'implicit_quality':implicitReport,'formats':formats,'benchmarks':benchmarks,'effect':true,'transition':true,
      'proxy':true,'layers':true,'smart':true,'smart_cases':smartCases.keys.toList(),'timeline':true,'watermark':true,'lossless_mask':true,'person_composite':true,'source_unchanged':true})}');
    print('WE_CUT_CANDIDATE_PASS');
  } catch(error,stack) {
    print('WE_CUT_CANDIDATE_FAIL stage=$_previousStage error=$error');
    debugPrint('$stack');
  } finally {
    if(cleanup!=null&&await cleanup.exists())await cleanup.delete(recursive:true);
  }
}
