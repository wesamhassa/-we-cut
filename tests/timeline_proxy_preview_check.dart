import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:path/path.dart' as p;
import '../lib/services/effects_plan.dart';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/recovery_files.dart';
import '../lib/services/timeline_preview_cache.dart';

void check(bool condition,String message){if(!condition)throw StateError(message);}
Future<void> reject(Future<void> Function() action)async{
  try{await action();}catch(_){return;}throw StateError('Expected rejection');
}
void rejectSync(void Function() action){try{action();}catch(_){return;}throw StateError('Expected rejection');}

Future<void> main(List<String> args)async{
  final dir=await Directory.systemTemp.createTemp('wecut_proxy_check_');
  try{
    final a=File(p.join(dir.path,'red.mp4')),b=File(p.join(dir.path,'blue.mp4')),sound=File(p.join(dir.path,'tone.wav'));
    for(final f in [a,b,sound]){await f.writeAsBytes([1,2,3,4],flush:true);}
    final clips=[
      TimelineClip(id:'one',file:a.path,label:'red',track:TimelineTrack.video,sourceFrames:300,inFrame:15,outFrame:105,hasAudio:true),
      TimelineClip(id:'two',file:b.path,label:'blue',track:TimelineTrack.video,sourceFrames:300,inFrame:0,outFrame:90,hasAudio:false,
        transition:TransitionKind.fade,transitionFrames:30),
      TimelineClip(id:'sound',file:sound.path,label:'audio',track:TimelineTrack.audio1,sourceFrames:300,inFrame:0,outFrame:105,
        startFrame:30,hasAudio:true,gain:.5),
    ];
    final project=TimelineProject(clips:clips);
    final plan=TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(1280,720),previewStart:75,previewMaxEdge:360);
    final full=TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(1280,720));
    final direct=TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(1280,720),previewStart:75);
    check(plan.canvas.width==360&&plan.canvas.height==202&&plan.frames==75,'Bounded preview canvas');
    check(full.canvas.width==1280&&full.proxyRequests.isEmpty&&direct.canvas.width==640,'Export and direct previews preserve existing settings');
    check(TimelinePreviewMode.automatic.resolve(preferEconomy:true)==TimelinePreviewMode.economy&&
      TimelinePreviewMode.automatic.resolve(preferEconomy:false)==TimelinePreviewMode.balanced,'Device mode resolution');
    final requests=plan.proxyRequests;
    check(requests.length==2&&requests.first.sourceStart==75&&requests.first.frames==30&&requests.last.frames==90,
      'Proxy slices extend to full transition boundary');
    rejectSync(()=>full.arguments('out.mp4',proxies:{requests.first.key:'proxy.mp4'}));
    rejectSync(()=>plan.arguments('out.mp4',proxies:{'unknown':'proxy.mp4'}));
    rejectSync(()=>requests.first.arguments(a.path));
    rejectSync(()=>TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(1280,720),previewMaxEdge:360).validate());
    final identity=await TimelinePreviewIdentity.capture(project);
    final key=identity.proxyKey(requests.first),comp=identity.compositeKey(plan,useProxies:true);
    final modified=project.replace(clips.first.withValues(effect:VideoEffectKind.warm));
    final modifiedPlan=TimelineRenderPlan(project:modified,originalCanvas:const LayerCanvas(1280,720),previewStart:75,previewMaxEdge:360);
    check(identity.proxyKey(modifiedPlan.proxyRequests.first)==key&&identity.compositeKey(modifiedPlan,useProxies:true)!=comp,
      'Effects invalidate composite but reuse source proxy');
    check(identity.compositeKey(plan,useProxies:false)!=comp,'Proxy and direct cache identities differ');
    await a.writeAsBytes([5,6,7,8,9],flush:true);
    await reject(identity.verify);
    final newIdentity=await TimelinePreviewIdentity.capture(project);
    check(newIdentity.proxyKey(requests.first)!=key&&newIdentity.compositeKey(plan,useProxies:true)!=comp,'Changed source invalidates cache');
    final root=Directory(p.join(dir.path,'cache'));
    final store=TimelinePreviewCache(root,maxBytes:100,maxEntries:2);
    var session=await store.open();
    await reject(()async{await store.open();});
    final k1=recoveryKey('first'),k2=recoveryKey('second'),k3=recoveryKey('third'),k4=recoveryKey('partial');
    Future<File> save(String k)async{await session.part(k).writeAsBytes(List<int>.filled(40,7),flush:true);return session.publish(k);}
    final f1=await save(k1);
    check(await session.lookup(k1)!=null,'Uses verified cache bytes');
    await f1.writeAsBytes(List<int>.filled(40,9),flush:true);
    check(await session.lookup(k1)==null,'Rejects same-size damaged cache payload');
    await save(k1);await Future<void>.delayed(const Duration(milliseconds:20));
    await save(k2);await Future<void>.delayed(const Duration(milliseconds:20));
    await reject(()async{await save(k3);}); // pinned media cannot exceed the hard published cache budget
    await session.abort(k3);session.releasePins();
    await save(k3);
    await session.part(k4).writeAsBytes([1,2,3],flush:true);
    await session.close();
    session=await store.open();
    check(!await session.part(k4).exists(),'Interrupted part removed');
    check(await session.lookup(k1)==null&&await session.lookup(k2)!=null&&await session.lookup(k3)!=null,'LRU byte/count budget applied after release');
    await session.close();
    session=await store.open();
    final unrelated=File(p.join(root.path,'user.txt'));await unrelated.writeAsString('keep');
    await session.clear();await session.close();
    check(await unrelated.exists()&&await a.exists()&&await b.exists()&&await sound.exists(),'Cache clear never deletes originals or unowned files');
    print('Preview-only quality, slice identity, invalidation, checksum, concurrency and LRU tests passed');
    if(!args.contains('--smoke'))return;
    Future<void> ff(List<String> values)async{
      final result=await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',...values]);
      if(result.exitCode!=0)throw StateError(result.stderr.toString());
    }
    await ff(['-f','lavfi','-i','color=red:s=640x360:r=30:d=10','-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=10',
      '-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',a.path]);
    await ff(['-f','lavfi','-i','color=blue:s=640x360:r=30:d=10','-c:v','libx264','-pix_fmt','yuv420p',b.path]);
    await ff(['-f','lavfi','-i','sine=frequency=880:sample_rate=48000:duration=10',sound.path]);
    Future<Map> probe(String path)async{
      final r=await Process.run('ffprobe',['-v','error','-show_streams','-show_format','-of','json',path]);
      check(r.exitCode==0,'FFprobe');
      return jsonDecode(r.stdout as String) as Map;
    }
    final paths=<String,String>{};
    final mediaStore=TimelinePreviewCache(Directory(p.join(dir.path,'realcache')));
    final realIdentity=await TimelinePreviewIdentity.capture(project);
    final lease=await mediaStore.open();
    try{
      for(final r in requests){
        final k=realIdentity.proxyKey(r),path=lease.part(k).path;
        await ff(r.arguments(path));
        final j=await probe(path),streams=j['streams'] as List,v=streams.single as Map;
        check(v['codec_type']=='video'&&int.parse(v['nb_frames'] as String)==r.frames&&
          math.max(v['width'] as int,v['height'] as int)<=360,'Proxy has exact frames, bounded dimensions, no audio');
        paths[r.key]=(await lease.publish(k)).path;
      }
      final proxied=p.join(dir.path,'proxied.mp4'),original=p.join(dir.path,'original.mp4');
      await ff(plan.arguments(proxied,proxies:paths));await ff(plan.arguments(original));
      for(final path in [proxied,original]){
        final j=await probe(path),streams=j['streams'] as List;
        final v=streams.firstWhere((s)=>s['codec_type']=='video') as Map;
        check(int.parse(v['nb_frames'] as String)==75&&v['width']==360&&v['height']==202,'Preview exact frames and dimensions');
        check(streams.any((s)=>s['codec_type']=='audio'&&s['sample_rate']=='48000'),'Original mixed audio kept');
      }
      Future<List<int>> pixel(String file,double at)async{
        final r=await Process.run('ffmpeg',['-v','error','-ss','$at','-i',file,'-vf','crop=2:2:20:80,format=rgb24',
          '-frames:v','1','-f','rawvideo','-'],stdoutEncoding:null);
        check(r.exitCode==0,'Preview pixel');
        return (r.stdout as List<int>).sublist(0,3);
      }
      final mid=await pixel(proxied,.1),ref=await pixel(original,.1),after=await pixel(proxied,1.2);
      check((mid[0]-ref[0]).abs()<25&&(mid[2]-ref[2]).abs()<25&&after[2]>180,'Proxy preserves transition timing');
      Future<double> tone(String file,double at,int frequency)async{
        final r=await Process.run('ffmpeg',['-v','error','-ss','$at','-i',file,'-t','0.2','-ac','1','-ar','48000','-f','s16le','-'],stdoutEncoding:null);
        check(r.exitCode==0,'Audio decode');
        final bytes=r.stdout as List<int>;var re=0.0,im=0.0;
        for(var i=0;i+1<bytes.length;i+=2){
          var v=bytes[i]+bytes[i+1]*256;if(v>=32768)v-=65536;
          final phase=2*math.pi*frequency*(i~/2)/48000;re+=v*math.cos(phase);im+=v*math.sin(phase);
        }
        return math.sqrt(re*re+im*im)/math.max(1,bytes.length);
      }
      final sourceTone=await tone(proxied,.05,440),refTone=await tone(original,.05,440),overlayTone=await tone(proxied,.05,880);
      check(sourceTone>100&&(sourceTone-refTone).abs()<40&&overlayTone>100,'Proxy preview uses original audio phase and mix');
      final resultKey=realIdentity.compositeKey(plan,useProxies:true);
      await File(proxied).copy(lease.part(resultKey).path);
      final saved=await lease.publish(resultKey);
      check(await recoveryDigest(saved)==await recoveryDigest(File(proxied)),'Complete preview byte equality');
    }finally{await lease.close();}
    final reopened=await mediaStore.open();
    try{
      check(await reopened.lookup(realIdentity.compositeKey(plan,useProxies:true))!=null,'Composite reuse after new cache session');
      for(final r in requests){check(await reopened.lookup(realIdentity.proxyKey(r))!=null,'Source proxy reuse');}
    }finally{await reopened.close();}
    print('Real FFmpeg proxy frame counts, overlap preview pixel comparison, original audio mix and cache reuse passed');
  }finally{await dir.delete(recursive:true);}
}
