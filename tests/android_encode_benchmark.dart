import 'dart:io';
import 'package:crypto/crypto.dart';
import '../lib/services/h264_encoder_policy.dart';
import '../lib/services/pro_export_plan.dart';
import '../lib/services/pro_export_service.dart';

/// Identical deterministic moving 720p source and two warm-up-aware runs for
/// both Android test targets. Results are emulator-only, not device speed claims.
Future<List<Map<String,Object>>> runEncodeBenchmark(
    Directory directory, Future<void> Function(List<String>) ff,
    {void Function(String)? onStage}) async {
  onStage?.call('benchmark_setup');
  final dir=await directory.createTemp('encoder_bench_');
  final created=<File>[];
  void check(bool ok,String description){if(!ok)throw StateError(description);}
  try {
    final src=File('${dir.path}/reference.mkv');
    await ff(['-f','lavfi','-i','testsrc2=s=1280x720:r=30:d=4',
      '-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=4',
      '-c:v','ffv1','-pix_fmt','yuv420p','-c:a','aac','-threads','2','-shortest',src.path]);
    final before=sha256.convert(await src.readAsBytes());
    onStage?.call('benchmark_probe_reference');
    final media=await ProExportMedia.probe(src);
    final result=<Map<String,Object>>[];
    for(var repeat=0;repeat<2;repeat++) {
      final job=ProExportJob(allowHardware:false);
      onStage?.call('benchmark_export_${repeat+1}');
      final output=await job.run(src,ProExportPlan(video:true,format:'mp4',
        durationMs:media.durationMs,hasAudio:true,videoKbps:5000,fps:30,maxEdge:1280),(_){});
      created.add(output);
      onStage?.call('benchmark_probe_${repeat+1}');
      final info=await ProExportMedia.probe(output);
      check(info.hasVideo&&info.hasAudio&&(info.durationMs-media.durationMs).abs()<150,'Benchmark streams/duration');
      final stats=File('${dir.path}/ssim_$repeat.txt');
      await ff(['-i',src.path,'-i',output.path,'-lavfi',
        '[0:v]settb=1/30,setpts=N[ref];[1:v]settb=1/30,setpts=N[enc];[ref][enc]ssim=stats_file=${stats.path}:shortest=1','-an','-f','null','-']);
      final values=RegExp(r'All:([0-9.]+)').allMatches(await stats.readAsString())
        .map((m)=>double.parse(m.group(1)!)).toList();
      check(values.length>=119&&values.length<=121,'Benchmark decoded frame count');
      final similarity=values.reduce((a,b)=>a+b)/values.length;
      check(similarity>=.85,'Benchmark similarity below initial threshold');
      final elapsed=job.elapsed.inMilliseconds;
      check(elapsed>0,'Benchmark duration');
      result.add({'codec':H264EncoderPolicy.name,'repeat':repeat+1,'width':1280,'height':720,
        'video_kbps':5000,'frames':values.length,'duration_ms':info.durationMs,'elapsed_ms':elapsed,
        'real_time_factor':(elapsed/info.durationMs),'ssim':similarity,'bytes':info.bytes});
      await output.delete();
      created.remove(output);
    }
    onStage?.call('benchmark_validate_source');
    check(sha256.convert(await src.readAsBytes())==before,'Benchmark source changed');
    return result;
  } finally {
    for(final file in created){if(await file.exists())await file.delete();}
    await dir.delete(recursive:true);
  }
}


/// A separate compatible AVC/AAC source measures automatic versus forced
/// software routes. Report fallback honestly; emulator is not a real device.
Future<List<Map<String,Object>>> runHybridRouteBenchmark(
    Directory directory, Future<void> Function(List<String>) ff) async {
  final dir=await directory.createTemp('hybrid_route_bench_');
  final created=<File>[];
  void check(bool ok,String message){if(!ok)throw StateError(message);}
  final rows=<Map<String,Object>>[];
  try {
    for(final height in [720,1080]) {
      final width=height==720?1280:1920, kbps=height==720?5000:8000;
      final src=File('${dir.path}/avc_$height.mp4');
      await ff(['-f','lavfi','-i','testsrc2=s=${width}x$height:r=30:d=4',
        '-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=4',
        ...H264EncoderPolicy.arguments(crf:18,maxEdge:width,fps:30),
        '-pix_fmt','yuv420p','-c:a','aac','-threads','2','-shortest',src.path]);
      final before=sha256.convert(await src.readAsBytes());
      final media=await ProExportMedia.probe(src);
      for(final automatic in [false,true]) {
        print('WE_CUT_QA_HYBRID ${height}p auto=$automatic');
        final job=ProExportJob(allowHardware:automatic);
        final out=await job.run(src,ProExportPlan(video:true,format:'mp4',
          durationMs:media.durationMs,hasAudio:true,videoKbps:kbps,maxEdge:width),(_){});
        created.add(out);
        final info=await ProExportMedia.probe(out);
        check(info.hasVideo&&info.hasAudio&&(info.durationMs-media.durationMs).abs()<150,'Hybrid A/V duration');
        check(job.hardwareAttempted==automatic,'Hybrid route attempt mismatch');
        final stats=File('${dir.path}/ssim_${height}_$automatic.txt');
        await ff(['-i',src.path,'-i',out.path,'-lavfi',
          '[0:v]settb=1/30,setpts=N[ref];[1:v]settb=1/30,setpts=N[enc];[ref][enc]ssim=stats_file=${stats.path}:shortest=1',
          '-an','-f','null','/dev/null']);
        final values=RegExp(r'All:([0-9.]+)').allMatches(await stats.readAsString())
          .map((m)=>double.parse(m.group(1)!)).toList();
        check(values.length>=119&&values.length<=121,'Hybrid decoded frame count');
        final similarity=values.reduce((a,b)=>a+b)/values.length;
        check(similarity>=.90,'Hybrid visual quality below threshold');
        final pcm=File('${dir.path}/audio_${height}_$automatic.pcm');
        await ff(['-i',out.path,'-map','0:a:0','-ac','1','-ar','48000','-f','s16le',pcm.path]);
        final samples=(await pcm.length())~/2;
        check((samples-192000).abs()<4800,'Hybrid decoded audio duration');
        rows.add({'width':width,'height':height,'auto':automatic,'engine':job.engine,
          'hardware_attempted':job.hardwareAttempted,'video_kbps':kbps,'elapsed_ms':job.elapsed.inMilliseconds,
          'duration_ms':info.durationMs,'ssim':similarity,'frames':values.length,'samples':samples,'bytes':info.bytes});
        await out.delete();created.remove(out);
      }
      check(sha256.convert(await src.readAsBytes())==before,'Hybrid benchmark source changed');
    }
    return rows;
  } finally {
    for(final file in created){if(await file.exists())await file.delete();}
    await dir.delete(recursive:true);
  }
}
