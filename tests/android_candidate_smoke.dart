import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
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

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home:Scaffold(body:Center(child:Text('WE CUT candidate QA')))));
  unawaited(checkCandidate());
}
void require(bool value,String description) {
  if(!value)throw StateError(description);
}
Future<void> ff(List<String> args) async {
  final session=await FFmpegKit.executeWithArguments(['-v','error','-y',...args]);
  if(!ReturnCode.isSuccess(await session.getReturnCode())) {
    throw StateError('Native FFmpeg failed: ${await session.getLogsAsString()}');
  }
}

Future<void> checkCandidate() async {
  Directory? cleanup;
  try {
    require(H264EncoderPolicy.candidate,'Candidate build flag missing');
    final root=await getApplicationDocumentsDirectory();
    final dir=await Directory(root.path).createTemp('candidate_');
    cleanup=dir;
    final src=File('${dir.path}/reference.mkv');
    // Native FFV1 supplies a lossless motion reference, without relying on x264.
    await ff(['-f','lavfi','-i','testsrc2=s=640x360:r=30:d=2',
      '-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=2',
      '-c:v','ffv1','-pix_fmt','yuv420p','-c:a','aac','-threads','2','-shortest',src.path]);
    final hash=sha256.convert(await src.readAsBytes()).toString();
    final media=await ProExportMedia.probe(src);
    require(media.hasVideo&&media.hasAudio,'Reference streams');
    final rows=<Map<String,Object>>[];
    for(final kbps in [1000,2500]) {
      final job=ProExportJob(allowHardware:false);
      final output=await job.run(src,ProExportPlan(video:true,format:'mp4',durationMs:media.durationMs,
        hasAudio:true,maxEdge:0,fps:30,videoKbps:kbps),(_){});
      final result=await ProExportMedia.probe(output);
      require(result.hasVideo&&result.hasAudio&&
        (result.durationMs-media.durationMs).abs()<120,'Candidate export streams/duration');
      final stats=File('${dir.path}/ssim_$kbps.txt');
      await ff(['-i',src.path,'-i',output.path,'-lavfi',
        '[0:v][1:v]ssim=stats_file=${stats.path}','-an','-f','null','-']);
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
      require((await ProExportMedia.probe(item)).hasVideo,'Missing candidate graph output');
    }
    require((await ProExportMedia.probe(transition)).hasAudio,'Transition audio missing');
    require(!(await ProExportMedia.probe(proxy)).hasAudio,'Proxy unexpectedly has audio');

    // All 256 grayscale values must survive lossless model-mask archiving.
    final plan=PersonIsolationPlan(source:src.path,sourceMs:2000,canvas:const LayerCanvas(640,360),
      hasAudio:true,startMs:0,durationMs:1000);
    final batch=plan.batches.single;
    final raw=File('${dir.path}/mask.gray');
    final length=plan.maskBytesFor(batch);
    await raw.writeAsBytes(List<int>.generate(length,(i)=>(i*31+i~/257)%256));
    final archive=File('${dir.path}/mask.mkv');
    final decoded=File('${dir.path}/decoded.gray');
    await ff(plan.maskCompressionArguments(batch,raw.path,archive.path));
    await ff(['-i',archive.path,'-map','0:v:0','-pix_fmt','gray','-f','rawvideo',decoded.path]);
    require(await decoded.length()==length&&
      sha256.convert(await decoded.readAsBytes())==sha256.convert(await raw.readAsBytes()),'Lossless FFV1 mask mismatch');
    require(sha256.convert(await src.readAsBytes()).toString()==hash,'Original source changed');
    debugPrint('WE_CUT_CANDIDATE_REPORT ${jsonEncode({'exports':rows,'effect':true,'transition':true,
      'proxy':true,'lossless_mask':true,'source_unchanged':true})}');
    debugPrint('WE_CUT_CANDIDATE_PASS');
  } catch(error,stack) {
    debugPrint('WE_CUT_CANDIDATE_FAIL $error');
    debugPrint('$stack');
  } finally {
    if(cleanup!=null&&await cleanup.exists())await cleanup.delete(recursive:true);
  }
}
