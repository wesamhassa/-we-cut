import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../lib/services/layer_render_plan.dart';
import '../lib/services/motion_tracker.dart';
import '../lib/services/smart_edit_plan.dart';

void check(bool ok,String reason){if(!ok)throw StateError(reason);}
void rejects(void Function() f){
  try{f();}on FormatException{return;}
  throw StateError('Expected rejection');
}
Future<ProcessResult> run(String exe,List<String> args,{bool binary=false})async{
  final result=await Process.run(exe,args,stdoutEncoding:binary?null:systemEncoding);
  if(result.exitCode!=0)throw StateError('$exe failed: ${result.stderr}');
  return result;
}
Future<void> ff(List<String> args)async{
  await run('ffmpeg',['-hide_banner','-loglevel','error','-y',...args]);
}
Future<List<int>> frame(String file,double sec)async{
  final r=await run('ffmpeg',['-v','error','-ss','$sec','-i',file,'-frames:v','1','-threads','1','-f','rawvideo','-pix_fmt','rgb24','-'],binary:true);
  return r.stdout as List<int>;
}
List<int> pixel(List<int> b,int width,int x,int y)=>b.sublist((y*width+x)*3,(y*width+x)*3+3);
int yellowX(List<int> data,int width){
  var min=width;
  for(var i=0;i<data.length;i+=3){
    if(data[i]>140&&data[i+1]>140&&data[i+2]<80)min=(i~/3)%width<min?(i~/3)%width:min;
  }
  return min;
}
Uint8List sampleFrames(){
  const count=7;
  final bytes=Uint8List(MotionTracker.frameBytes*count);
  final rng=Random(42);
  final pattern=List.generate(24*16,(_)=>40+rng.nextInt(160));
  for(var f=0;f<count;f++){
    final offset=f*MotionTracker.frameBytes;
    bytes.fillRange(offset,offset+MotionTracker.frameBytes,15);
    if(f==6)continue;
    for(var y=0;y<16;y++){
      for(var x=0;x<24;x++){
        bytes[offset+(26+f+y)*160+20+f*3+x]=pattern[y*24+x]+f*2;
      }
    }
  }
  return bytes;
}

Future<void> main(List<String> args)async{
  const region=TrackRegion(20,26,24,16),canvas=LayerCanvas(320,180);
  final track=MotionTracker.analyze(sampleFrames(),region,1400);
  check(track.lost&&track.points.length==6&&track.endMs==1200,'Stops when target disappears');
  for(var i=0;i<6;i++){
    check(track.points[i].x==20+i*3&&track.points[i].y==26+i,'Tracks known displacement');
  }
  rejects(()=>MotionTracker.analyze(Uint8List(MotionTracker.frameBytes),region,200));
  rejects(()=>const TrackRegion(150,80,24,16).validate());
  rejects(()=>MotionTracker.extractionArguments('a','a',200));
  final plan=SmartEditPlan(source:'video.mp4',sourceMs:2000,canvas:canvas,hasAudio:true,keyScreen:KeyScreen.green,track:track);
  check(plan.requiredFilters.containsAll(['chromakey','overlay','despill','sendcmd','drawbox']),'Capability list');
  rejects(()=>plan.arguments('video.mp4'));
  rejects(()=>plan.arguments('out.mp4',encoderThreads:8));
  final bounded=plan.arguments('out.mp4',encoderThreads:1);
  check(bounded.join(' ').contains('apad=whole_len=96000,atrim=end_sample=96000'),'Finite exact audio sample budget');
  check(bounded.where((v)=>v=='-threads').length>=2&&bounded[bounded.lastIndexOf('-threads')+1]=='1','Bounded decode and encode threads');
  rejects(()=>SmartEditPlan(source:'in',sourceMs:2000,canvas:canvas,hasAudio:false,stabilize:true,track:track).validate());
  rejects(()=>const SmartEditPlan(source:'in',sourceMs:2000,canvas:canvas,hasAudio:false,keyScreen:KeyScreen.green,backdrop:SmartBackdrop.image).validate());
  final sample=SmartEditPlan(source:'in',sourceMs:2000,canvas:canvas,hasAudio:false,track:track,previewStartMs:800);
  check(sample.arguments('out').join(' ').contains('drawbox@tracked=x=32:y=30'),'Preview track position starts at correct point');
  print('Smart plan and motion tracker checks passed');
  if(!args.contains('--smoke'))return;
  final dir=await Directory.systemTemp.createTemp('wecut_smart_');
  try{
    String file(String name)=>'${dir.path}/$name';
    final source=file('source.mp4'),bg=file('background.png');
    await ff(['-f','lavfi','-i','color=0x00ff00:s=320x180:r=30:d=2,drawbox=x=100:y=60:w=80:h=60:c=red:t=fill',
      '-f','lavfi','-i','sine=frequency=440:duration=2','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',source]);
    await ff(['-f','lavfi','-i','color=white:s=100x100','-frames:v','1','-threads','1',bg]);
    final original=await File(source).readAsBytes();
    final keyFile=file('key.mp4');
    await ff(SmartEditPlan(source:source,sourceMs:2000,canvas:canvas,hasAudio:true,keyScreen:KeyScreen.green,
      backdrop:SmartBackdrop.image,backgroundImage:bg).arguments(keyFile));
    final b=await frame(keyFile,.5);
    final white=pixel(b,320,10,10),red=pixel(b,320,120,80);
    check(white.every((v)=>v>220)&&red[0]>180&&red[1]<70,'Color background replaced, foreground preserved');
    final clean=file('clean.mp4');
    await ff(SmartEditPlan(source:source,sourceMs:2000,canvas:canvas,hasAudio:true,stabilize:true,
      denoise:.5,sharpness:.5,deflicker:true,balance:.5).arguments(clean));
    final probe=await run('ffprobe',['-v','error','-show_entries','format=duration:stream=codec_type','-of','default=noprint_wrappers=1',clean]);
    check(probe.stdout.toString().contains('codec_type=audio')&&probe.stdout.toString().contains('duration=2.000000'),'Enhancement preserves duration and audio');
    final raw=file('frames.raw');
    await ff(MotionTracker.extractionArguments(source,raw,2000));
    check(await File(raw).length()==MotionTracker.frameBytes*10,'Native tracking frame extraction');
    final marker=file('track.mp4');
    await ff(SmartEditPlan(source:source,sourceMs:2000,canvas:canvas,hasAudio:true,track:track).arguments(marker));
    final early=yellowX(await frame(marker,.1),320),late=yellowX(await frame(marker,.9),320),gone=yellowX(await frame(marker,1.6),320);
    check((early-40).abs()<5&&late>early+12&&gone==320,'Tracking box moves and disappears when tracking lost');
    final after=await File(source).readAsBytes();
    check(after.length==original.length&&List.generate(after.length,(i)=>after[i]==original[i]).every((x)=>x),'Source remains unchanged');
    print('Smart FFmpeg smoke checks passed');
  }finally{await dir.delete(recursive:true);}
}
