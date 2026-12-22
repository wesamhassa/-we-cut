import 'dart:io';
import 'dart:typed_data';
import '../lib/services/brand_watermark.dart';
import '../lib/services/pro_export_plan.dart';
import '../lib/services/hybrid_export_policy.dart';

void check(bool ok,String message){if(!ok)throw StateError(message);}
Future<void> command(List<String> args)async{
  final result=await Process.run('ffmpeg',['-v','error',...args]);
  if(result.exitCode!=0)throw StateError('${result.stderr}');
}
Future<void> frame(String path,int w,int h,double t)async{
  final result=await Process.run('ffmpeg',['-v','error','-ss','$t','-i',path,
    '-frames:v','1','-f','rawvideo','-pix_fmt','gray','-'],stdoutEncoding:null);
  check(result.exitCode==0,'Decode branded frame: ${result.stderr}');
  final bytes=result.stdout as List<int>;
  check(bytes.length==w*h,'Dimensions changed unexpectedly');
  var cornerInk=0, outsideInk=0;
  for(var y=0;y<h;y++)for(var x=0;x<w;x++){
    if(bytes[y*w+x]<=100)continue;
    if(x>w*.72 && y>h*.65)cornerInk++;else outsideInk++;
  }
  check(cornerInk>10,'Visible logo absent at $t');
  check(outsideInk==0,'Logo extends outside the expected corner');
}
Future<void> main(List<String> args)async{
  final tmpCache=await Directory.systemTemp.createTemp('wecut_brand_cache_');
  try {
    final files=[for(var i=0;i<3;i++)File('${tmpCache.path}/$i.png')];
    final clock=Stopwatch()..start();
    await Future.wait(files.map(BrandWatermark.write));
    final firstElapsed=clock.elapsedMicroseconds;
    final original=await files.first.readAsBytes();
    for(final file in files){
      final bytes=await file.readAsBytes();
      check(bytes.length==original.length&&List.generate(bytes.length,(i)=>bytes[i]==original[i]).every((v)=>v),'Concurrent watermark bytes');
    }
    final copy=BrandWatermark.png();copy[0]=0;
    check(BrandWatermark.png()[0]==137,'Public copy cannot mutate cached logo');
    clock.reset();
    for(var i=0;i<20;i++)check(BrandWatermark.png()[0]==137,'Warm logo');
    print('Watermark cache: initial concurrent files ${firstElapsed}us; 20 warm copies ${clock.elapsedMicroseconds}us');
  } finally {await tmpCache.delete(recursive:true);}
  final logo=BrandWatermark.png();
  check(logo.length>100 && logo[0]==137 && logo[1]==80,'PNG signature');
  final header=ByteData.sublistView(logo);
  check(header.getUint32(16)==384 && header.getUint32(20)==120,'Logo geometry');
  const plan=ProExportPlan(video:true,format:'mp4',durationMs:1500,hasAudio:true,
    videoKbps:2500,watermark:true);
  check(HybridExportPolicy.eligible(plan,android:true),'Branded explicit bitrate can accelerate');
  var rejected=false;
  try{plan.arguments('source.mp4','out.mp4');}on FormatException{rejected=true;}
  check(rejected,'Watermark requested without PNG must not succeed');
  final cmd=plan.arguments('source.mp4','out.mp4',watermarkPath:'wordmark.png');
  check(cmd.contains('[branded]') && cmd.contains('wordmark.png'),'Graph and asset included');
  const clean=ProExportPlan(video:true,format:'mp4',durationMs:1500,hasAudio:true);
  check(!clean.arguments('a.mp4','b.mp4').contains('[branded]'),'Clean intermediates');
  if(args.contains('--smoke')){
    final tmp=await Directory.systemTemp.createTemp('wecut_brand_test_');
    try{
      final image=File('${tmp.path}/wecut.png');await BrandWatermark.write(image);
      for(final size in [[640,360],[360,640]]){
        final w=size[0],h=size[1];
        final source='${tmp.path}/source-$w.mp4';
        final output='${tmp.path}/branded-$w.mp4';
        await command(['-y','-f','lavfi','-i','color=black:s=${w}x$h:r=25:d=2',
          '-f','lavfi','-i','sine=frequency=440:duration=2','-c:v','libx264','-c:a','aac',source]);
        final before=await File(source).readAsBytes();
        final selection=ProExportPlan(video:true,format:'mp4',durationMs:1500,hasAudio:true,
          selection:true,startMs:200,watermark:true);
        await command(selection.arguments(source,output,watermarkPath:image.path));
        await frame(output,w,h,.10);await frame(output,w,h,.75);await frame(output,w,h,1.40);
        final probe=await Process.run('ffprobe',['-v','error','-select_streams','a:0',
          '-show_entries','stream=codec_type','-of','default=nw=1',output]);
        check(probe.exitCode==0 && '${probe.stdout}'.contains('audio'),'Audio retained');
        final after=await File(source).readAsBytes();
        check(before.length==after.length && List.generate(before.length,(i)=>before[i]==after[i]).every((x)=>x),'Source unchanged');
      }
    }finally{await tmp.delete(recursive:true);}
    print('WE CUT watermark decoded in landscape and portrait at start/middle/end; audio and source preserved.');
  }
  print('WE CUT deterministic PNG and plan checks passed.');
}
