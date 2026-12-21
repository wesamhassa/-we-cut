import 'dart:io';
import 'dart:typed_data';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/person_isolation_plan.dart';

void check(bool ok,String why){if(!ok)throw StateError(why);}
void rejects(void Function() f){
  try{f();}on FormatException{return;}
  throw StateError('Expected rejection');
}
Future<ProcessResult> run(String exe,List<String> args,{bool binary=false})async{
  final r=await Process.run(exe,args,stdoutEncoding:binary?null:systemEncoding);
  if(r.exitCode!=0)throw StateError('$exe: ${r.stderr}');
  return r;
}
Future<void> ff(List<String> args)async{await run('ffmpeg',['-hide_banner','-loglevel','error','-y',...args]);}
Future<List<int>> frame(String file)async{
  final r=await run('ffmpeg',['-v','error','-ss','0.4','-i',file,'-frames:v','1','-threads','1','-f','rawvideo','-pix_fmt','rgb24','-'],binary:true);
  return r.stdout as List<int>;
}
List<int> pixel(List<int> b,int w,int x,int y)=>b.sublist((y*w+x)*3,(y*w+x)*3+3);
Future<void> main(List<String> args)async{
  const canvas=LayerCanvas(320,180);
  const p=PersonIsolationPlan(source:'video.mp4',sourceMs:60000,canvas:canvas,hasAudio:true,startMs:5000,durationMs:30000);
  p.validate();
  check(p.maskCanvas.width==256&&p.maskCanvas.height==144&&p.frameCount==450,'Model input');
  check(p.batches.length==4&&p.batches.first.durationMs==8000&&p.peakBatchBytes<p.rawBytes,'Bounded batches');
  check(p.rawBytes==256*144*450*3&&p.maskBytes==p.rawBytes~/3,'Storage bound');
  check(p.extractionArguments('frame.raw',batch:p.batches.first).contains('5.000'),'Selected range');
  rejects(()=>p.extractionArguments('frame.raw'));
  rejects(()=>p.extractionArguments('video.mp4'));
  rejects(()=>p.arguments('mask','mask'));
  rejects(()=>const PersonIsolationPlan(source:'a',sourceMs:700000,canvas:canvas,hasAudio:false,startMs:0,durationMs:600001).validate());
  rejects(()=>const PersonIsolationPlan(source:'a',sourceMs:10000,canvas:canvas,hasAudio:false,startMs:0,durationMs:7000,preview:true).validate());
  check(const PersonIsolationPlan(source:'a',sourceMs:10000,canvas:LayerCanvas(180,320),hasAudio:false,startMs:0,durationMs:1000).maskCanvas.height==256,'Portrait mask');
  print('Person isolation plan checks passed');
  if(!args.contains('--smoke'))return;
  final dir=await Directory.systemTemp.createTemp('wecut_person_test_');
  try{
    String file(String name)=>'${dir.path}/$name';
    final source=file('source.mp4'),mask=file('mask.gray'),raw=file('frames.rgb'),image=file('blue.png');
    await ff(['-f','lavfi','-i','color=0x00ff00:s=320x180:r=30:d=2,drawbox=x=100:y=60:w=80:h=60:c=red:t=fill',
      '-f','lavfi','-i','sine=frequency=440:duration=2','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',source]);
    final original=await File(source).readAsBytes();
    await ff(['-f','lavfi','-i','color=blue:s=160x160','-frames:v','1','-threads','1',image]);
    PersonIsolationPlan plan(PersonBackground bg,{bool preview=false,bool audio=true})=>PersonIsolationPlan(source:source,
      sourceMs:2000,canvas:canvas,hasAudio:audio,startMs:200,durationMs:1300,preview:preview,background:bg,backgroundImage:image);
    final white=plan(PersonBackground.white);
    await ff(white.extractionArguments(raw));
    check(await File(raw).length()==white.rawBytes,'Extracted RGB frames match expected count');
    final m=white.maskCanvas;
    final masks=Uint8List(white.maskBytes);
    for(var frame=0;frame<white.frameCount;frame++){
      for(var y=48;y<96;y++){
        for(var x=80;x<144;x++){masks[(frame*m.height+y)*m.width+x]=255;}
      }
    }
    await File(mask).writeAsBytes(masks);
    final whiteOut=file('white.mp4');
    await ff(white.arguments(mask,whiteOut));
    final b=await frame(whiteOut),bg=pixel(b,320,10,10),fg=pixel(b,320,120,80);
    check(bg.every((v)=>v>220)&&fg[0]>180&&fg[1]<70,'White background and original subject pixels');
    final preview=file('preview.mp4');
    await ff(plan(PersonBackground.image,preview:true,audio:false).arguments(mask,preview));
    final sample=await frame(preview),blue=pixel(sample,160,5,5),subject=pixel(sample,160,60,40);
    check(blue[2]>180&&blue[0]<80&&subject[0]>180,'Preview mask alignment and replacement image');
    final blur=file('blur.mp4');
    await ff(plan(PersonBackground.blur).arguments(mask,blur));
    final blurSample=await frame(blur);
    check(pixel(blurSample,320,120,80)[0]>180,'Blurred background preserves subject');
    final probe=await run('ffprobe',['-v','error','-show_entries','format=duration:stream=codec_type','-of','default=noprint_wrappers=1',whiteOut]);
    check(probe.stdout.toString().contains('codec_type=audio')&&probe.stdout.toString().contains('duration=1.300000'),'Audio and selected clip duration');
    final current=await File(source).readAsBytes();
    check(current.length==original.length&&List.generate(current.length,(i)=>current[i]==original[i]).every((x)=>x),'Original file remains unchanged');
    print('Person mask compositing smoke checks passed');
  }finally{await dir.delete(recursive:true);}
}
