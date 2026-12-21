import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/timeline_audio_processing.dart';
import '../lib/services/timeline_preview_cache.dart';

void check(bool ok,String message){if(!ok)throw StateError(message);}
void reject(void Function() f){try{f();}catch(_){return;}throw StateError('Expected rejection');}
Future<ProcessResult> run(List<String> args,{bool verbose=false})async{
  final r=await Process.run('ffmpeg',['-hide_banner',if(!verbose)...['-loglevel','error'],'-y',...args]);
  check(r.exitCode==0,'FFmpeg: ${r.stderr}');return r;
}
double rms(Uint8List bytes){
  final b=ByteData.sublistView(bytes);var sum=0.0;
  for(var i=0;i+1<b.lengthInBytes;i+=2){final x=b.getInt16(i,Endian.little)/32768;sum+=x*x;}
  return math.sqrt(sum/(b.lengthInBytes~/2));
}
Future<void> main(List<String> args)async{
  const settings=TimelineAudioSettings(noiseDb:9,highPassHz:80,midDb:2,compressor:true);
  const master=TimelineAudioMaster(target:TimelineLoudnessTarget.speech);
  check(settings.active&&settings.latencySamples==1200,'FFT latency');
  reject(()=>const TimelineAudioSettings(noiseDb:25).validate());
  reject(()=>const TimelineAudioSettings(ratio:double.nan).validate());
  reject(()=>const TimelineAudioMaster(gainDb:13).validate());
  check(!TimelineAudioSettings.preset(TimelineAudioPreset.original).active,'Original preset');
  final d=await Directory.systemTemp.createTemp('wecut_audio_');
  try{
    final a='${d.path}/a.mp4',b='${d.path}/b.wav';
    final main=TimelineClip(id:'a',file:a,label:'a',track:TimelineTrack.video,sourceFrames:180,inFrame:0,outFrame:180,hasAudio:true,audioSettings:settings);
    final sound=TimelineClip(id:'b',file:b,label:'b',track:TimelineTrack.audio1,sourceFrames:180,inFrame:0,outFrame:90,hasAudio:true,startFrame:60,gain:.4);
    final project=TimelineProject(clips:[main,sound],master:master);
    final restored=TimelineProject.fromJson(jsonDecode(jsonEncode(project.toJson())) as Map<String,dynamic>);
    check(jsonEncode(restored.toJson())==jsonEncode(project.toJson()),'Audio settings and master roundtrip');
    final legacy=project.toJson()..remove('master');
    for(final c in legacy['clips'] as List){(c as Map).remove('audioSettings');}
    final migrated=TimelineProject.fromJson(legacy);
    check(!migrated.clip('a').audioSettings.active&&migrated.master.target==TimelineLoudnessTarget.off,'Old drafts default to original audio');
    final split=project.split('a',90,'second');
    check(split.clip('second').audioSettings.noiseDb==9&&split.master.target==master.target,'Split retains processing and master');
    final history=TimelineHistory(project)..push(split);history.undo();
    check(history.current.master.target==master.target,'Undo master');
    const canvas=LayerCanvas(320,180);
    final full=TimelineRenderPlan(project:project,originalCanvas:canvas);
    final wet=TimelineRenderPlan(project:project,originalCanvas:canvas,previewStart:30);
    final dry=TimelineRenderPlan(project:project,originalCanvas:canvas,previewStart:30,audioBypass:true);
    reject(()=>full.arguments('out.mp4'));
    reject(()=>TimelineRenderPlan(project:project,originalCanvas:canvas,audioBypass:true).arguments('out.mp4'));
    check(full.loudnessAnalysisArguments().contains('[measure]')&&!full.loudnessAnalysisArguments().join(' ').contains(':v:0'),'Audio-only analysis');
    final m=TimelineLoudnessMeasurement.fromLog('prefix {"input_i":"-24.3","input_tp":"-14","input_lra":"1.5","input_thresh":"-34.3","target_offset":"0.1"} suffix');
    check(m.integrated==-24.3&&!m.unmeasurable,'First pass JSON');
    check(TimelineLoudnessMeasurement.fromLog('{"input_i":"-inf","input_tp":"-inf","input_lra":"0","input_thresh":"-70","target_offset":"inf"}').unmeasurable,'Silent measurement');
    reject(()=>TimelineLoudnessMeasurement.fromLog('{"input_i":"invalid"}'));
    check(wet.arguments('wet.mp4').join(' ').contains('afftdn')&&!dry.arguments('dry.mp4').join(' ').contains('afftdn'),'Wet and dry branches');
    await File(a).writeAsBytes([1]);await File(b).writeAsBytes([2]);
    final identity=await TimelinePreviewIdentity.capture(project);
    check(identity.compositeKey(wet,useProxies:true)!=identity.compositeKey(dry,useProxies:true),'A/B cache identity');
    print('Audio model, range validation, draft migration, split, history, A/B cache and measured normalization passed');
    if(!args.contains('--smoke'))return;
    await run(['-f','lavfi','-i','color=red:s=320x180:r=30:d=6','-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=6','-af','volume=0.5','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',a]);
    await run(['-f','lavfi','-i','sine=frequency=880:sample_rate=48000:duration=6',b]);
    final analysis=await run(full.loudnessAnalysisArguments(),verbose:true);
    final measured=TimelineLoudnessMeasurement.fromLog(analysis.stderr as String);
    check(!measured.unmeasurable,'Actual measurement');
    final output='${d.path}/full.mp4',wp='${d.path}/wet.mp4',dp='${d.path}/dry.mp4';
    await run(full.arguments(output,measurement:measured));await run(wet.arguments(wp));await run(dry.arguments(dp));
    final result=await run(['-i',output,'-af','loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json','-vn','-f','null','-'],verbose:true);
    final level=TimelineLoudnessMeasurement.fromLog(result.stderr as String);
    check((level.integrated+16).abs()<1.2,'Integrated loudness: ${level.integrated}');
    Future<void> probe(String path,int count)async{
      final r=await Process.run('ffprobe',['-v','error','-show_streams','-show_format','-of','json',path]);
      check(r.exitCode==0,'Readable output');
      final j=jsonDecode(r.stdout as String) as Map,streams=j['streams'] as List;
      final v=streams.firstWhere((s)=>s['codec_type']=='video') as Map;
      check(int.parse(v['nb_frames'] as String)==count,'Exact output frames');
      check(streams.any((s)=>s['codec_type']=='audio'&&s['sample_rate']=='48000'),'48 kHz audio');
      check((double.parse(j['format']['duration'] as String)-count/30).abs()<.08,'Exact A/V duration');
    }
    await probe(output,180);await probe(wp,150);await probe(dp,150);
    Future<Uint8List> pcm(String path,String? filter)async{
      final r=await Process.run('ffmpeg',['-v','error','-i',path,if(filter!=null)...['-af',filter],'-vn','-ac','1','-ar','48000','-f','s16le','-'],stdoutEncoding:null);
      check(r.exitCode==0,'PCM decode ${r.stderr}');return Uint8List.fromList(r.stdout as List<int>);
    }
    check(rms(await pcm(wp,null))>rms(await pcm(dp,null))*1.25,'A/B changes actual loudness');
    final tone='${d.path}/tone.wav';
    await run(['-f','lavfi','-i','sine=frequency=1000:sample_rate=48000:duration=2',tone]);
    final baseline=rms(await pcm(tone,null));
    final eq=const TimelineAudioSettings(midDb:8).filters(96000).join(',');
    final comp=const TimelineAudioSettings(compressor:true,thresholdDb:-30,ratio:4).filters(96000).join(',');
    check(rms(await pcm(tone,eq))>baseline*1.8,'EQ boosts 1 kHz');
    check(rms(await pcm(tone,comp))<baseline*.85,'Compressor attenuates loud tone');
    final burst='${d.path}/burst.raw',out='${d.path}/burst_out.raw',data=ByteData(48000*2);
    for(var i=24000;i<36000;i++){data.setInt16(i*2,(8000*math.sin(2*math.pi*440*i/48000)).round(),Endian.little);}
    await File(burst).writeAsBytes(data.buffer.asUint8List());
    await run(['-f','s16le','-ar','48000','-ac','1','-i',burst,'-af',const TimelineAudioSettings(noiseDb:12).filters(48000).join(','),'-f','s16le',out]);
    final samples=ByteData.sublistView(await File(out).readAsBytes());
    var first=0;while(first<samples.lengthInBytes~/2&&samples.getInt16(first*2,Endian.little).abs()<300){first++;}
    check(samples.lengthInBytes==96000&&(first-24000).abs()<150,'FFT delay compensation: $first');
    print('Real FFmpeg audio verified: ${level.integrated} LUFS, exact frames, wet/dry, EQ, compressor and compensated noise-filter latency');
  }finally{await d.delete(recursive:true);}
}
