import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../lib/services/render_performance_policy.dart';
import '../lib/services/effects_plan.dart';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/pro_export_plan.dart';
import '../lib/services/timeline_preview_cache.dart';
import '../lib/services/recovery_files.dart';

void check(bool ok,String message){if(!ok)throw StateError(message);}
void reject(void Function() f){try{f();}catch(_){return;}throw StateError('Expected rejection');}
Future<void> main(List<String> args)async{
  const healthy=PersonDeviceStatus(4*1024*mib,false,false,false,availableMemoryBytes:2*1024*mib,cpuCount:8);
  const low=PersonDeviceStatus(512*mib,false,true,false,availableMemoryBytes:256*mib,cpuCount:4);
  const warm=PersonDeviceStatus(512*mib,false,false,false,thermalSevere:true);
  const hot=PersonDeviceStatus(512*mib,false,false,true);
  const full=PersonDeviceStatus(32*mib,false,false,false);
  final balanced=RenderPerformancePolicy.fromStatus(healthy),economy=RenderPerformancePolicy.fromStatus(low);
  check(balanced.encoderThreads==2&&balanced.automaticPreviewFrames==180&&balanced.cacheBytes==192*mib,'Balanced policy');
  check(economy.encoderThreads==1&&economy.automaticPreviewFrames==90&&economy.cacheBytes==48*mib&&economy.cacheEntries==16,'Low memory policy');
  final tight4k=RenderPerformancePolicy.fromStatus(const PersonDeviceStatus(4*1024*mib,false,false,false,
    availableMemoryBytes:1024*mib,cpuCount:8));
  check(!tight4k.economy&&tight4k.encoderThreads==2,'Keep general rendering profile');
  check(tight4k.encoderThreadsFor(sourceEdge:3840)==1,'Bound 4K decode/encode memory');
  check(tight4k.encoderThreadsFor(sourceEdge:1920)==2,'No penalty for known HD media');
  check(tight4k.encoderThreadsFor()==1&&balanced.encoderThreadsFor(sourceEdge:3840)==2,
    'Conservative unknown original size; preserve balanced devices');
  check(economy.encoderThreadsFor(sourceEdge:3840)==1,'Economy keeps one thread');

  check(RenderPerformancePolicy.fromStatus(warm).economy&&RenderPerformancePolicy.fromStatus(null).economy,'Warm or unknown conservative');
  check(RenderPerformancePolicy.fromStatus(full).cacheBytes==0,'No cache on tight storage');
  check(RenderPerformancePolicy.blocked(hot)!=null&&RenderPerformancePolicy.blocked(full)!=null,'Critical heat and low storage stop');
  check(RenderPerformancePolicy.blocked(low,estimatedOutputBytes:500*mib)!=null,'Known output budget');
  check(RenderPerformancePolicy.blocked(healthy,estimatedOutputBytes:500*mib)==null,'Adequate space');
  var current=healthy,alerts=0;
  final guard=RenderResourceGuard(()async=>current,interval:const Duration(hours:1));
  await guard.start(onBlocked:(_)=>alerts++);
  current=hot;await guard.poll();await guard.poll();
  check(alerts==1&&guard.failure!=null,'Critical heat triggers exactly one cancellation');
  reject(guard.check);guard.close();
  final unavailable=RenderResourceGuard(()async=>throw StateError('Telemetry unavailable'),interval:const Duration(hours:1));
  check((await unavailable.start(onBlocked:(_)=>alerts++)).economy,'Unavailable telemetry defaults to economy');
  unavailable.close();
  final dir=await Directory.systemTemp.createTemp('wecut_performance_');
  try{
    final video=p.join(dir.path,'source.mp4'),sound=p.join(dir.path,'sound.wav');
    final clips=<TimelineClip>[
      for(var i=0;i<6;i++)TimelineClip(id:'v$i',file:video,label:'Video $i',track:TimelineTrack.video,sourceFrames:300,inFrame:0,outFrame:300,hasAudio:true,
        transition:i==0?TransitionKind.cut:TransitionKind.fade,transitionFrames:i==0?0:15),
      for(var i=0;i<2;i++)TimelineClip(id:'o$i',file:video,label:'Overlay $i',track:TimelineTrack.overlay,sourceFrames:300,inFrame:0,outFrame:90,hasAudio:true,startFrame:180+i*300),
      for(var i=0;i<2;i++)for(var j=0;j<2;j++)TimelineClip(id:'a$i$j',file:sound,label:'Audio $i$j',track:i==0?TimelineTrack.audio1:TimelineTrack.audio2,sourceFrames:300,inFrame:0,outFrame:150,
        hasAudio:true,startFrame:120+j*300,gain:.2),
    ];
    final project=TimelineProject(clips:clips),canvas=const LayerCanvas(320,180);
    final export=TimelineRenderPlan(project:project,originalCanvas:canvas);
    final preview=TimelineRenderPlan(project:project,originalCanvas:canvas,previewStart:285,previewMaxEdge:360,previewFrameLimit:90);
    check(project.clips.length==12&&export.frames==1725&&preview.frames==90,'Max clip count, long timeline, short economy preview');
    reject(()=>TimelineRenderPlan(project:project,originalCanvas:canvas,previewFrameLimit:90).validate());
    reject(()=>export.arguments('out.mp4',encoderThreads:8));
    final one=export.arguments('out.mp4',encoderThreads:1),two=export.arguments('out.mp4',encoderThreads:2);
    check(one.length==two.length&&one.asMap().entries.where((e)=>e.value!=two[e.key]).length==1,'Resource profile only changes encoder threads');
    final pro=ProExportPlan(video:true,format:'mp4',durationMs:10000,hasAudio:true,maxEdge:1920,fps:60,crf:18);
    final proArgs=pro.arguments('in.mp4','out.mp4',encoderThreads:1);
    check(proArgs.contains('fps=60')||proArgs.any((x)=>x.contains('fps=60')),'Professional export retains chosen FPS');
    check(proArgs.contains('18')&&proArgs.contains('-threads'),'Quality and thread settings');
    final cache=await TimelinePreviewCache(Directory(p.join(dir.path,'cache')),maxBytes:80,maxEntries:2).open();
    try{
      Future<void> publish(String key)async{await cache.part(key).writeAsBytes(List.filled(40,1),flush:true);await cache.publish(key);}
      final a=recoveryKey('a'),b=recoveryKey('b'),c=recoveryKey('c');
      await publish(a);await publish(b);
      var refused=false;
      try{await publish(c);}on StateError catch(e){refused=e.toString().contains('capacity');}
      check(refused,'Pinned hard cache budget');
      await cache.abort(c);cache.releasePins();await publish(c);
      check(await cache.lookup(c)!=null,'Freed cache space reused');
    }finally{await cache.close();}
    print('Adaptive resource policy, hard pinned cache budget, runtime block and unchanged output settings passed');
    if(!args.contains('--smoke'))return;
    Future<void> ff(List<String> a)async{
      final r=await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',...a]);check(r.exitCode==0,'FFmpeg: ${r.stderr}');
    }
    await ff(['-f','lavfi','-i','testsrc2=s=320x180:r=30:d=10','-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=10',
      '-c:v','libx264','-preset','ultrafast','-pix_fmt','yuv420p','-c:a','aac','-shortest',video]);
    await ff(['-f','lavfi','-i','sine=frequency=880:sample_rate=48000:duration=10',sound]);
    final output=p.join(dir.path,'long.mp4'),sample=p.join(dir.path,'short.mp4');
    final watch=Stopwatch()..start();
    final command=export.arguments(output,encoderThreads:1);
    if(await File('/usr/bin/time').exists()){
      final r=await Process.run('/usr/bin/time',['-f','peak_rss_kib=%M','ffmpeg','-hide_banner','-loglevel','error',...command]);
      check(r.exitCode==0,'Long render: ${r.stderr}');print(r.stderr);
    }else{await ff(command);}
    watch.stop();print('Long project desktop elapsed ms: ${watch.elapsedMilliseconds}');
    await ff(preview.arguments(sample,encoderThreads:1));
    Future<void> probe(String f,int frames)async{
      final r=await Process.run('ffprobe',['-v','error','-show_streams','-show_format','-of','json',f]);check(r.exitCode==0,'ffprobe');
      final j=jsonDecode(r.stdout as String) as Map,streams=j['streams'] as List;
      final v=streams.firstWhere((s)=>s['codec_type']=='video') as Map;
      check(v['width']==320&&v['height']==180&&int.parse(v['nb_frames'] as String)==frames,'Exact frames and dimensions');
      check(streams.any((s)=>s['codec_type']=='audio'&&s['sample_rate']=='48000'),'Audio retained');
      check((double.parse(j['format']['duration'] as String)-frames/30).abs()<.08,'A/V duration');
    }
    await probe(output,1725);await probe(sample,90);
    print('Real 57.5s, 12-clip stress project and 3-second preview retained dimensions, frames and audio.');
  }finally{await dir.delete(recursive:true);}
}
