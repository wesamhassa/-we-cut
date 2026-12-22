import 'dart:async';
import 'dart:io';
import 'qa_audio_tone.dart';
import 'package:crypto/crypto.dart';
import '../lib/services/h264_encoder_policy.dart';
import '../lib/services/mp4_layout.dart';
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
    final before=await sha256.bind(src.openRead()).first;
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
    check((await sha256.bind(src.openRead()).first)==before,'Benchmark source changed');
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
      final before=await sha256.bind(src.openRead()).first;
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
      check((await sha256.bind(src.openRead()).first)==before,'Hybrid benchmark source changed');
    }
    return rows;
  } finally {
    for(final file in created){if(await file.exists())await file.delete();}
    await dir.delete(recursive:true);
  }
}


/// Full-size SDR motion + audio, with a black lower band reserved for the logo.
/// Expensive pixel comparisons stay in native FFmpeg; only the mark band is
/// read into Dart, and input digests stream instead of buffering whole videos.
Future<Map<String,Object>> runHighResolutionBenchmark(
    Directory directory, Future<void> Function(List<String>) ff) async {
  final dir=await directory.createTemp('high_resolution_bench_');
  final created=<File>[];
  final rows=<Map<String,Object>>[];
  final sourceDirectory=Directory('${directory.parent.path}/qa-input');
  void check(bool condition,String description) {
    if(!condition)throw StateError(description);
  }
  Future<int?> peakRssKiB() async {
    // Process lifetime high-water mark, including Flutter/native allocations,
    // not per-export peak or physical-device RAM. Optional on restricted OSes.
    try {
      final match=RegExp(r'^VmHWM:\s+(\d+)\s+kB',multiLine:true)
          .firstMatch(await File('/proc/self/status').readAsString());
      return match==null?null:int.tryParse(match.group(1)!);
    } catch(_) {return null;}
  }
  try {
    for(final height in [1080,2160]) {
      final width=height==1080?1920:3840;
      const uhdSeconds=int.fromEnvironment('WE_CUT_QA_UHD_SECONDS',defaultValue:60);
      check(const [60,300,600].contains(uhdSeconds),'Unknown endurance profile');
      final seconds=height==1080?4:uhdSeconds;
      final kbps=height==1080?8000:24000;
      final frames=seconds*30;
      final bandTop=height*4~/5;
      // Identical host-generated source for both engines. No native fixture
      // encoder allocations contaminate the per-export process RSS samples.
      final src=File('${sourceDirectory.path}/source_$height.mp4');
      check(await src.exists(),'Missing prevalidated host fixture');
      final before=await sha256.bind(src.openRead()).first;
      final media=await ProExportMedia.probe(src);
      check(media.sourceWidth==width&&media.sourceHeight==height&&media.sourceFps==30,
          'High-resolution source dimensions/FPS mismatch');
      final referencePcm=File('${dir.path}/source_$height.pcm');
      await ff(['-i',src.path,'-map','0:a:0','-ac','1','-ar','48000','-f','s16le',referencePcm.path]);
      final reference=await measureQaWindows(referencePcm,seconds);
      final referenceTone=reference.first;
      check(reference.every((t)=>t.rms>.05&&t.rms<.15&&t.toneEnergy>=.95),
          'Host fixture audio signal is invalid');

      for(final automatic in [false,true]) {
        print('WE_CUT_QA_HIGH_RES export ${height}p auto=$automatic');
        final peakBefore=await peakRssKiB();
        final job=ProExportJob(allowHardware:automatic);
        var last=0.0;
        // Sample current process RSS during export only. This includes Flutter
        // and native allocations, is not a guaranteed peak, and does not
        // include the separate emulator process or system hardware buffers.
        var rssBaseline=0,rssPeak=0,rssSamples=0;
        void sampleRss(){
          try{
            final match=RegExp(r'^VmRSS:\s+(\d+)\s+kB',multiLine:true)
                .firstMatch(File('/proc/self/status').readAsStringSync());
            final rss=match==null?0:int.tryParse(match.group(1)!)??0;
            if(rss>0){
              if(rssSamples==0)rssBaseline=rss;
              if(rss>rssPeak)rssPeak=rss;
              rssSamples++;
            }
          }catch(_){}
        }
        sampleRss();
        final sampler=Timer.periodic(const Duration(milliseconds:200),(_)=>sampleRss());
        late File out;
        try {
          out=await job.run(src,ProExportPlan(video:true,format:'mp4',
          durationMs:media.durationMs,hasAudio:true,maxEdge:width,
          videoKbps:kbps,watermark:true),(value){
          check(value.isFinite&&value>=last&&value<=1,'High-resolution progress regressed');
          last=value;
        });
        }finally{sampler.cancel();sampleRss();}
        created.add(out);
        final peakAfter=await peakRssKiB();
        final info=await ProExportMedia.probe(out);
        check(last==1&&info.hasVideo&&info.hasAudio&&
            info.sourceWidth==width&&info.sourceHeight==height&&info.sourceFps==30&&
            (info.durationMs-media.durationMs).abs()<150,
            'High-resolution export dimensions/FPS/tracks/duration');
        check(job.hardwareAttempted==automatic,'High-resolution route attempt mismatch');
        check(job.optimizedWatermark==(job.engine=='ffmpeg'&&media.directYuv420Watermark),
          'Direct SDR watermark route mismatch');
        check(job.bypassedIdentityScale==(width==3840&&height==2160&&job.engine=='ffmpeg'&&media.directYuv420Watermark),
          'UHD identity resize route mismatch');
        check(await Mp4Layout.isFastStart(out),'High-resolution MP4 is not fast-start');
        print('WE_CUT_QA_HIGH_RES quality ${height}p auto=$automatic');
        final stats=File('${dir.path}/quality_${height}_$automatic.txt');
        // Compare all frames outside the designated logo band, at native size.
        await ff(['-threads','2','-i',src.path,'-threads','2','-i',out.path,
          '-filter_complex_threads','1','-lavfi',
          '[0:v]crop=iw:${height*3~/4}:0:0,settb=1/30,setpts=N[ref];'
          '[1:v]crop=iw:${height*3~/4}:0:0,settb=1/30,setpts=N[enc];'
          '[ref][enc]ssim=stats_file=${stats.path}:shortest=1',
          '-an','-f','null','-']);
        final values=RegExp(r'All:([0-9.]+)').allMatches(await stats.readAsString())
          .map((m)=>double.parse(m.group(1)!)).toList();
        check(values.length==frames,'High-resolution decoded frame count: ${values.length}/$frames');
        final similarity=values.reduce((a,b)=>a+b)/values.length;
        final minimum=values.reduce((a,b)=>a<b?a:b);
        check(similarity>=.90&&minimum>=.85,'High-resolution visual quality below gate');
        final pcm=File('${dir.path}/audio_${height}_$automatic.pcm');
        await ff(['-i',out.path,'-map','0:a:0','-ac','1','-ar','48000','-f','s16le',pcm.path]);
        final samples=(await pcm.length())~/2;
        check((samples-seconds*48000).abs()<4800,'High-resolution decoded audio duration');
        final output=await measureQaWindows(pcm,seconds);
        final windows=<Map<String,double>>[];
        for(var index=0;index<output.length;index++){
          final gain=output[index].rms/reference[index].rms;
          check(output[index].toneEnergy>=.95&&gain>=.95&&gain<=1.05,
              'Audio changed at window $index');
          windows.add({'tone':output[index].toneEnergy,'gain':gain});
        }
        final outputTone=output.first;
        final audioGain=outputTone.rms/referenceTone.rms;
        await pcm.delete();
        final ink=<int>[];
        final markFrame=File('${dir.path}/mark.gray');
        // Confirm that the mark is present, legible and inside its intended
        // bottom-right region, including both ends of the long video.
        final checks=height==1080?[.6,2.0,3.4]:[.5,seconds*.15,seconds*.5,seconds*.85,seconds-.5];
        for(final position in checks) {
          await ff(['-threads','2','-ss','$position','-i',out.path,
            '-frames:v','1','-vf','crop=iw:${height-bandTop}:0:$bandTop',
            '-f','rawvideo','-pix_fmt','gray',markFrame.path]);
          final pixels=await markFrame.readAsBytes();
          check(pixels.length==width*(height-bandTop),'Logo test band dimensions');
          var count=0,other=0,minX=width,maxX=0,minY=height,maxY=0;
          for(var y=bandTop;y<height;y++){
            for(var x=0;x<width;x++){
              if(pixels[(y-bandTop)*width+x]<=100)continue;
              if(x<width*.75||y<height*.82){other++;continue;}
              count++;
              if(x<minX)minX=x;if(x>maxX)maxX=x;
              if(y<minY)minY=y;if(y>maxY)maxY=y;
            }
          }
          check(count>width*height*.0002&&other<10&&
            maxX>minX&&maxY>minY&&(maxX-minX+1)/(maxY-minY+1)>2.3&&
            maxX<width*.98&&maxY<height*.99,'High-resolution logo missing/misplaced/distorted');
          ink.add(count);
        }
        rows.add({'width':width,'height':height,'fps':info.sourceFps,'auto':automatic,
          'engine':job.engine,'hardware_attempted':job.hardwareAttempted,'video_kbps':kbps,
          'elapsed_ms':job.elapsed.inMilliseconds,'duration_ms':info.durationMs,
          'real_time_factor':job.elapsed.inMilliseconds/info.durationMs,'ssim':similarity,
          'min_frame_ssim':minimum,'frames':values.length,'samples':samples,'bytes':info.bytes,
          'audio_windows':windows,'source_audio_rms':referenceTone.rms,'source_audio_tone_energy':referenceTone.toneEnergy,
          'audio_tone_energy':outputTone.toneEnergy,'audio_gain_ratio':audioGain,
          'fast_start':true,'watermark_ink':ink,'source_sdr_eligible':media.directYuv420Watermark,
          'source_sha256':before.toString(),'encoder_threads':job.encoderThreadsUsed,
          'rss_baseline_kib':rssBaseline,'rss_sampled_peak_kib':rssPeak,'rss_samples':rssSamples,
          'optimized_watermark':job.optimizedWatermark,'identity_scale_bypassed':job.bypassedIdentityScale,'peak_rss_before_kib':peakBefore??0,
          'peak_rss_after_kib':peakAfter??0});
        await out.delete();created.remove(out);
      }
      if(height==2160) {
        print('WE_CUT_QA_HIGH_RES active 4K cancellation');
        // Cancel only this job while statistics are arriving, and confirm
        // source integrity and zero additional exported output files.
        final exports=Directory('${directory.parent.path}/exports');
        final existing=await exports.list().map((e)=>e.path).toSet();
        final cancellation=ProExportJob(allowHardware:false);
        Future<void>? pending;
        var rejected=false;
        try {
          final out=await cancellation.run(src,ProExportPlan(video:true,format:'mp4',
              durationMs:media.durationMs,hasAudio:true,maxEdge:width,videoKbps:kbps,
              watermark:true),(value) {
            if(value>0&&value<1&&pending==null)pending=cancellation.cancel();
          });
          created.add(out);
        } on ProExportCancelled {rejected=true;}
        if(pending!=null)await pending;
        final remaining=await exports.list().map((e)=>e.path).toSet();
        check(rejected&&pending!=null&&remaining.length==existing.length&&
            remaining.containsAll(existing),'Active 4K cancellation or cleanup failed');
      }
      check((await sha256.bind(src.openRead()).first)==before,'High-resolution source changed');
    }
    return {'rows':rows,'fixture_recipe':3,'uhd_seconds':const int.fromEnvironment('WE_CUT_QA_UHD_SECONDS',defaultValue:60),'active_4k_cancellation':true,'source_unchanged':true};
  } finally {
    for(final file in created){if(await file.exists())await file.delete();}
    await dir.delete(recursive:true);
  }
}
