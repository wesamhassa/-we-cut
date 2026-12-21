import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:path/path.dart' as p;
import '../lib/services/layer_render_plan.dart';
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/recovery_files.dart';
import '../lib/services/studio_draft_store.dart';

void check(bool condition,String message){if(!condition)throw StateError(message);}
void reject(void Function() operation){try{operation();}catch(_){return;}throw StateError('Expected rejection');}
TimelineClip clip(String id,String file,TimelineTrack track,int length,{int start=0,int input=0,bool audio=true,double gain=1})=>
  TimelineClip(id:id,file:file,label:id,track:track,sourceFrames:300,inFrame:input,outFrame:input+length,
    hasAudio:audio,startFrame:start,gain:gain);
Future<void> main(List<String> args)async{
  final a=clip('a','a.mp4',TimelineTrack.video,90,input:15,gain:.5);
  final b=clip('b','b.mp4',TimelineTrack.video,90,audio:false);
  final pip=clip('pip','pip.mp4',TimelineTrack.overlay,30,start:30,audio:false);
  final sound1=clip('s1','one.wav',TimelineTrack.audio1,120,start:15,gain:.5);
  final sound2=clip('s2','two.wav',TimelineTrack.audio2,60,start:45,gain:.5);
  final project=TimelineProject(clips:[a,b,pip,sound1,sound2]);
  check(project.duration==180&&project.placement('b').start==90,'Gapless video');
  final split=project.split('a',30,'new');
  check(split.duration==180&&split.clip('new').inFrame==45&&split.placement('new').start==30,'Split uses source offset and preserves timing');
  final splitAudio=project.split('s1',75,'newaudio');
  check(splitAudio.placement('newaudio').start==75&&splitAudio.clip('newaudio').inFrame==60,'Timed split preserves source offset');
  reject(()=>project.split('a',3,'short'));
  reject(()=>project.add(clip('overlap','different.wav',TimelineTrack.audio1,10,start:20)));
  reject(()=>project.remove('a')); // audio still extends beyond the new video end
  reject(()=>project.replace(sound1.withValues(startFrame:100)));
  final moved=project.moveTimed('pip',88,playhead:90);
  check(moved.placement('pip').start==90,'Snaps to playhead / boundary');
  final reordered=project.reorderVideo('b',0);
  check(reordered.placement('b').start==0&&reordered.placement('a').start==90&&reordered.placement('s1').start==15,'Ripple order with absolute audio');
  final history=TimelineHistory(project)..push(split)..push(reordered);
  history.undo();check(identical(history.current,split),'Undo');
  history.redo();check(identical(history.current,reordered),'Redo');
  history.undo();history.push(moved);check(!history.canRedo,'New edit clears redo');
  final restored=TimelineProject.fromJson(jsonDecode(jsonEncode(project.toJson())) as Map<String,dynamic>);
  check(jsonEncode(restored.toJson())==jsonEncode(project.toJson()),'Lossless project roundtrip');
  final plan=TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(320,180));
  final preview=TimelineRenderPlan(project:project,originalCanvas:const LayerCanvas(320,180),previewStart:75);
  check(plan.frames==180&&preview.frames==105&&preview.canvas.width==160,'Preview interval and resolution');
  check(plan.arguments('out.mp4').contains('-filter_complex'),'Composable plan');
  reject(()=>plan.arguments(a.file));
  final dir=await Directory.systemTemp.createTemp('wecut_timeline_');
  try{
    final paths=[for(final name in ['a.mp4','b.mp4','pip.mp4','one.wav','two.wav']) p.join(dir.path,name)];
    for(final path in paths){await File(path).writeAsBytes([1,2,3],flush:true);}
    Future<void> ff(List<String> options)async{
      final r=await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',...options]);
      if(r.exitCode!=0)throw StateError('FFmpeg: ${r.stderr}');
    }
    TimelineClip relocate(TimelineClip c,String path)=>TimelineClip(id:c.id,file:path,label:c.label,track:c.track,
      sourceFrames:c.sourceFrames,inFrame:c.inFrame,outFrame:c.outFrame,hasAudio:c.hasAudio,startFrame:c.startFrame,gain:c.gain,corner:c.corner);
    final real=TimelineProject(clips:[for(var i=0;i<project.clips.length;i++)relocate(project.clips[i],paths[i])]);
    final store=StudioDraftStore(Directory(p.join(dir.path,'drafts')));
    final stamp=await RecoveryFileStamp.capture(paths.first);
    await store.save(StudioDraftKind.timeline,stamp,{'project':real.toJson(),'playhead':75},paths);
    final saved=(await store.load(StudioDraftKind.timeline,paths.first))!;
    check(await saved.filesAvailable()&&saved.assets.length==4,'Timeline recovery tracks all unique assets');
    await store.delete(saved.id);
    for(final path in paths){check(await File(path).exists(),'Draft deletion preserves media');}
    print('Multitrack frame model, validation, history and recovery passed');
    if(!args.contains('--smoke'))return;
    await ff(['-f','lavfi','-i','color=red:s=320x180:r=30:d=10','-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=10',
      '-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',paths[0]]);
    await ff(['-f','lavfi','-i','color=blue:s=320x180:r=30:d=10','-c:v','libx264','-pix_fmt','yuv420p',paths[1]]);
    await ff(['-f','lavfi','-i','color=green:s=320x180:r=30:d=10','-c:v','libx264','-pix_fmt','yuv420p',paths[2]]);
    await ff(['-f','lavfi','-i','sine=frequency=880:sample_rate=48000:duration=10',paths[3]]);
    await ff(['-f','lavfi','-i','sine=frequency=660:sample_rate=48000:duration=10',paths[4]]);
    final full=TimelineRenderPlan(project:real,originalCanvas:const LayerCanvas(320,180));
    final seek=TimelineRenderPlan(project:real,originalCanvas:const LayerCanvas(320,180),previewStart:75);
    final output=p.join(dir.path,'full.mp4'),sample=p.join(dir.path,'sample.mp4');
    await ff(full.arguments(output));await ff(seek.arguments(sample));
    Future<void> probe(String path,int frames,int width,int height)async{
      final r=await Process.run('ffprobe',['-v','error','-show_streams','-show_format','-of','json',path]);
      check(r.exitCode==0,'Valid output');
      final j=jsonDecode(r.stdout as String) as Map<String,dynamic>, streams=j['streams'] as List;
      final v=streams.firstWhere((s)=>s['codec_type']=='video') as Map;
      check(v['width']==width&&v['height']==height&&int.parse(v['nb_frames'] as String)==frames,'Exact frame count and output dimensions');
      check(streams.any((s)=>s['codec_type']=='audio'&&s['sample_rate']=='48000'),'Mixed audio stream');
      check((double.parse((j['format'] as Map)['duration'] as String)-frames/30).abs()<.08,'Output duration');
    }
    await probe(output,180,320,180);await probe(sample,105,160,90);
    Future<List<int>> pixels(String path,double at,int x,int y)async{
      final r=await Process.run('ffmpeg',['-v','error','-ss','$at','-i',path,'-vf','crop=2:2:$x:$y,format=rgb24',
        '-frames:v','1','-f','rawvideo','-'],stdoutEncoding:null);
      check(r.exitCode==0,'Decode frame');
      return (r.stdout as List<int>).sublist(0,3);
    }
    final red=await pixels(output,.3,20,20),over=await pixels(output,1.5,270,145);
    final after=await pixels(output,2.3,270,145),blue=await pixels(output,3.3,20,20);
    final previewBlue=await pixels(sample,.8,20,20);
    check(red[0]>180&&red[2]<60&&over[1]>85&&over[0]<80&&after[0]>180&&blue[2]>180&&previewBlue[2]>180,'Base cuts, overlay enable/disable, preview match');
    Future<double> tone(String path,double at,int frequency)async{
      final r=await Process.run('ffmpeg',['-v','error','-ss','$at','-i',path,'-t','0.2','-ac','1','-ar','48000','-f','s16le','-'],stdoutEncoding:null);
      check(r.exitCode==0,'Decode mixed audio');
      final bytes=r.stdout as List<int>;
      var re=0.0,im=0.0;
      for(var i=0;i+1<bytes.length;i+=2){
        var sample=bytes[i]+bytes[i+1]*256;if(sample>=32768)sample-=65536;
        final phase=2*math.pi*frequency*(i~/2)/48000;
        re+=sample*math.cos(phase);im+=sample*math.sin(phase);
      }
      return math.sqrt(re*re+im*im)/math.max(1,bytes.length);
    }
    check(await tone(output,.1,440)>100&&await tone(output,.1,880)<40,'Original audio before soundtrack');
    check(await tone(output,1.7,440)>100&&await tone(output,1.7,880)>100&&await tone(output,1.7,660)>100,'Three simultaneous sources');
    check(await tone(output,3.2,440)<40&&await tone(output,3.2,880)>100&&await tone(output,3.2,660)>100,'Silence inserts at video cut without shifting other tracks');
    check(await tone(output,5,880)<40&&await tone(output,5,660)<40,'No audio after track end');
    check(await tone(sample,.7,880)>100&&await tone(sample,.7,660)>100,'Preview audio aligned with project');
    print('Real FFmpeg composite verifies exact frames, output pixels, source cut, both audio lanes and sliced preview');
  }finally{await dir.delete(recursive:true);}
}
