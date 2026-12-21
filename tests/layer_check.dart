import 'dart:io';
import '../lib/services/layer_render_plan.dart';

void check(bool ok,String message){if(!ok)throw StateError(message);}
void rejects(void Function() f){
  try{f();}on FormatException{return;}
  throw StateError('Expected validation error');
}
Future<ProcessResult> run(String exe,List<String> args,{bool binary=false})async{
  final r=await Process.run(exe,args,stdoutEncoding:binary?null:systemEncoding);
  if(r.exitCode!=0)throw StateError('$exe failed: ${r.stderr}');
  return r;
}
Future<void> ff(List<String> args)async{
  await run('ffmpeg',['-hide_banner','-loglevel','error','-y',...args]);
}
Future<List<int>> pixels(String path,double sec)async{
  final r=await run('ffmpeg',['-v','error','-ss','$sec','-i',path,'-frames:v','1','-threads','1','-f','rawvideo','-pix_fmt','rgb24','-'],binary:true);
  return (r.stdout as List<int>);
}
List<int> redBounds(List<int> bytes,int width){
  var minX=width,minY=99999,maxX=-1,maxY=-1,count=0;
  for(var i=0;i<bytes.length;i+=3){
    if(bytes[i]>130&&bytes[i+1]<70&&bytes[i+2]<70){
      final x=(i~/3)%width,y=(i~/3)~/width;
      if(x<minX)minX=x;
      if(y<minY)minY=y;
      if(x>maxX)maxX=x;
      if(y>maxY)maxY=y;
      count++;
    }
  }
  return [minX,minY,maxX,maxY,count];
}
int greenCount(List<int> bytes){
  var count=0;
  for(var i=0;i<bytes.length;i+=3){if(bytes[i]<65&&bytes[i+1]>85&&bytes[i+2]<65)count++;}
  return count;
}
Future<void> main(List<String> args)async{
  const a=LayerTransform(0,0,.25),b=LayerTransform(1,1,.5);
  final middle=a.at(b,.5);
  check(middle.x==.5&&middle.y==.5&&middle.size==.375,'Interpolation');
  check(a.at(b,-1).size==a.size&&a.at(b,2).size==b.size,'Clamping');
  rejects(()=>const LayerTransform(-1,0,.3).validate());
  const canvas=LayerCanvas(320,180);
  check(canvas.half().width==160&&canvas.half().height==90,'Preview dimensions');
  check(LayerCanvas.fromAspect(9/16).width==1080,'Portrait canvas');
  VisualLayer logo(String path)=>VisualLayer(source:path,isVideo:false,startMs:500,endMs:3500,from:a,to:b);
  VisualLayer pip(String path)=>VisualLayer(source:path,isVideo:true,sourceDurationMs:2000,startMs:1000,endMs:3000,
    from:const LayerTransform(1,0,.2),to:const LayerTransform(1,0,.2));
  AudioLayer audio(String path)=>AudioLayer(source:path,startMs:1000,endMs:3000,sourceDurationMs:2000,gain:.5);
  LayerRenderPlan plan(String base,String png,String video,String sound,{int? start,bool keep=true,bool includeAudio=true,bool includeVideo=true})=>
    LayerRenderPlan(source:base,sourceMs:4000,canvas:canvas,baseHasAudio:true,keepBaseAudio:keep,
      visuals:[logo(png),if(includeVideo)pip(video)],audio:[if(includeAudio)audio(sound)],previewStartMs:start,previewLengthMs:1000);
  final p=plan("base ' فيديو.mp4",'logo.png','pip.mp4','audio.wav');
  check(p.durationMs==4000&&p.hasOutputAudio,'Duration and audio');
  final command=p.arguments('out.mp4');
  check(command.contains("base ' فيديو.mp4")&&command.contains('logo.png'),'Paths are argument tokens');
  check(command.join(' ').contains('adelay=1000:all=1')&&command.join(' ').contains('amix=inputs=2'),'Mix graph');
  rejects(()=>p.arguments('logo.png'));
  rejects(()=>AudioLayer(source:'a',startMs:0,endMs:3000,sourceDurationMs:2000).validate(4000));
  rejects(()=>VisualLayer(source:'v',isVideo:true,startMs:0,endMs:2500,from:a,to:b,sourceDurationMs:1000).validate(4000));
  final preview=plan('base','logo','pip','audio',start:2000);
  check(preview.durationMs==1000&&preview.arguments('out').join(' ').contains('clip((t+1.500)/3.000'),'Preview keyframe offset');
  check(!plan('base','logo','pip','audio',keep:false,includeAudio:false).hasOutputAudio,'Mute base');
  print('Layer plan checks passed');
  if(!args.contains('--smoke'))return;
  final dir=await Directory.systemTemp.createTemp('wecut_layers_');
  try{
    String file(String name)=>'${dir.path}/$name';
    final base=file('base.mp4'),png=file('logo.png'),video=file('pip.mp4'),sound=file('audio.wav');
    await ff(['-f','lavfi','-i','color=black:s=320x180:r=30:d=4','-f','lavfi','-i','sine=frequency=440:duration=4','-c:v','libx264','-c:a','aac','-shortest',base]);
    await ff(['-f','lavfi','-i','color=red:s=100x100','-frames:v','1','-threads','1',png]);
    await ff(['-f','lavfi','-i','color=green:s=100x100:r=30:d=2','-c:v','libx264','-pix_fmt','yuv420p',video]);
    await ff(['-f','lavfi','-i','sine=frequency=880:duration=2',sound]);
    final original=await File(base).readAsBytes();
    final output=file('composite.mp4');
    final finalPlan=plan(base,png,video,sound);
    await ff(finalPlan.arguments(output));
    final before=redBounds(await pixels(output,.2),320);
    final early=redBounds(await pixels(output,.8),320);
    final midPixels=await pixels(output,2);
    final mid=redBounds(midPixels,320);
    final late=redBounds(await pixels(output,3.2),320);
    final after=redBounds(await pixels(output,3.8),320);
    check(before.last==0&&after.last==0&&early.last>1000,'Visual time boundaries');
    check(mid[0]>early[0]&&late[0]>mid[0]&&mid.last>early.last&&late.last>mid.last,'Position and scaling');
    check(greenCount(midPixels)>500,'Second visual layer');
    check(greenCount(await pixels(output,3.2))==0,'Second layer ends');
    final probe=await run('ffprobe',['-v','error','-show_entries','format=duration:stream=codec_type','-of','default=noprint_wrappers=1',output]);
    check(probe.stdout.toString().contains('codec_type=audio')&&probe.stdout.toString().contains('duration=4.000000'),'Output sound and duration');
    final sample=file('sample.mp4');
    await ff(plan(base,png,video,sound,start:2000).arguments(sample));
    final scaled=redBounds(await pixels(sample,0),160);
    check((scaled[0]*2-mid[0]).abs()<12&&(scaled[1]*2-mid[1]).abs()<12,'Preview position parity');
    final silent=file('silent.mp4');
    await ff(plan(base,png,video,sound,keep:false,includeAudio:false,includeVideo:false).arguments(silent));
    final streams=await run('ffprobe',['-v','error','-show_entries','stream=codec_type','-of','csv=p=0',silent]);
    check(!streams.stdout.toString().contains('audio'),'Muted output');
    final current=await File(base).readAsBytes();
    check(original.length==current.length&&List.generate(original.length,(i)=>original[i]==current[i]).every((v)=>v),'Original preserved');
    print('FFmpeg multi-layer smoke checks passed');
  }finally{await dir.delete(recursive:true);}
}
