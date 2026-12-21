import 'dart:io';
import 'dart:math' as math;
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
Future<List<int>> frame(String file,double time)async{
  final r=await run('ffmpeg',['-v','error','-ss','$time','-i',file,'-frames:v','1','-threads','1','-f','rawvideo','-pix_fmt','rgb24','-'],binary:true);
  return r.stdout as List<int>;
}
List<int> pixel(List<int> b,int w,int x,int y)=>b.sublist((y*w+x)*3,(y*w+x)*3+3);
bool red(List<int> p)=>p[0]>180&&p[1]<80&&p[2]<80;
bool blue(List<int> p)=>p[2]>180&&p[0]<80&&p[1]<80;
bool white(List<int> p)=>p.every((v)=>v>220);
PersonIsolationPlan plan(int duration,{PersonQuality quality=PersonQuality.balanced,String source='input.mp4',int start=0,LayerCanvas canvas=const LayerCanvas(256,256)})=>
  PersonIsolationPlan(source:source,sourceMs:700000,canvas:canvas,hasAudio:true,startMs:start,durationMs:duration,background:PersonBackground.white,quality:quality);
Future<void> main(List<String> args)async{
  final normal=plan(600000),eco=plan(600000,quality:PersonQuality.economy),detail=plan(600000,quality:PersonQuality.detail);
  check(normal.batches.length==75&&normal.frameCount==9000,'Ten-minute selection');
  check(normal.peakBatchBytes==256*256*120*4,'Balanced peak raw workspace');
  check(eco.peakBatchBytes==192*192*80*4&&eco.peakBatchBytes<normal.peakBatchBytes,'Economy storage and sampling rate');
  check(detail.peakBatchBytes==256*256*240*4,'High temporal resolution bounded');
  for(final duration in [200,7999,8000,8001,8499,8500,16001,600000]){
    for(final quality in PersonQuality.values){
      final p=plan(duration,quality:quality);
      var cursor=0,frames=0;
      for(final batch in p.batches){
        check(batch.offsetMs==cursor&&batch.durationMs<=8499,'Contiguous bounded intervals');
        cursor+=batch.durationMs;frames+=batch.frames(p.maskFps);
      }
      check(cursor==duration&&frames==p.frameCount,'No dropped or duplicated inferred frames');
      check(p.maskManifest().startsWith('ffconcat version 1.0\nfile mask_0000.mkv\n'),'Safe manifest');
    }
  }
  rejects(()=>normal.extractionArguments('frames.raw'));
  rejects(()=>normal.extractionArguments('frames.raw',batch:const PersonMaskBatch(1,7000,8000)));
  check(normal.extractionArguments('frames.raw',batch:normal.batches[1]).contains('8.000'),'Seek offset');
  check(normal.arguments('masks.ffconcat','output',compressed:true).contains('concat'),'Compressed mask input');
  print('Batch planning, frame counts, quality budgets passed');
  if(!args.contains('--smoke'))return;
  final dir=await Directory.systemTemp.createTemp('wecut_batch_');
  try{
    String file(String name)=>'${dir.path}/$name';
    final source=file('source.mp4'),manifest=file('masks.ffconcat');
    await ff(['-f','lavfi','-i','color=green:s=320x180:r=30:d=18,drawbox=x=40:y=50:w=60:h=60:c=red:t=fill,drawbox=x=200:y=50:w=60:h=60:c=blue:t=fill',
      '-f','lavfi','-i','sine=frequency=440:duration=18','-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',source]);
    final original=await File(source).readAsBytes();
    final actual=plan(17400,quality:PersonQuality.economy,source:source,start:200,canvas:const LayerCanvas(320,180));
    final expected=BytesBuilder(copy:false);
    final m=actual.maskCanvas;
    for(final batch in actual.batches){
      final raw=file('frames.rgb'),gray=file('mask.gray'),archive=file(batch.fileName);
      await ff(actual.extractionArguments(raw,batch:batch));
      check(await File(raw).length()==actual.rawBytesFor(batch),'Actual RGB batch size');
      await File(raw).delete();
      final mask=Uint8List(actual.maskBytesFor(batch));
      final left=batch.index.isEven?24:120;
      for(var f=0;f<batch.frames(actual.maskFps);f++){
        for(var y=30;y<66;y++){
          for(var x=left;x<left+36;x++){mask[(f*m.height+y)*m.width+x]=255;}
        }
        // A small graduated edge tests full-range lossless reconstruction.
        mask[f*m.width*m.height+2]=64;
        mask[f*m.width*m.height+3]=128;
      }
      expected.add(mask);
      await File(gray).writeAsBytes(mask);
      await ff(actual.maskCompressionArguments(batch,gray,archive));
      await File(gray).delete();
      check(await File(archive).length()<mask.length,'Synthetic mask archive is smaller');
    }
    await File(manifest).writeAsString(actual.maskManifest());
    final decoded=file('decoded.gray');
    await ff(['-f','concat','-safe','1','-i',manifest,'-map','0:v:0','-pix_fmt','gray','-threads','1','-f','rawvideo',decoded]);
    final decodedBytes=await File(decoded).readAsBytes(),expectedBytes=expected.takeBytes();
    check(decodedBytes.length==expectedBytes.length,'No mask frames lost between archives');
    for(var i=0;i<decodedBytes.length;i++){if(decodedBytes[i]!=expectedBytes[i])throw StateError('Lossless mask mismatch at $i');}
    await File(decoded).delete();
    final output=file('output.mp4');
    await ff(actual.arguments(manifest,output,compressed:true));
    for(final (time,leftOn) in [(7.8,true),(8.1,false),(15.8,false),(16.1,true)]){
      final pixels=await frame(output,time),left=pixel(pixels,320,70,80),right=pixel(pixels,320,230,80);
      check(leftOn?red(left)&&white(right):white(left)&&blue(right),'Mask timing at $time');
    }
    final probe=await run('ffprobe',['-v','error','-show_entries','format=duration:stream=codec_type','-of','default=noprint_wrappers=1',output]);
    check(probe.stdout.toString().contains('codec_type=audio')&&probe.stdout.toString().contains('duration=17.400000'),'Long output duration and audio');
    for(final time in [7.9,8.0,15.9,16.0]){
      final a=await run('ffmpeg',['-v','error','-ss','$time','-i',output,'-t','0.15','-vn','-ac','1','-ar','8000','-f','s16le','-'],binary:true);
      final bytes=Uint8List.fromList(a.stdout as List<int>);
      final view=ByteData.sublistView(bytes);
      var sum=0.0;
      for(var i=0;i<bytes.length;i+=2){final v=view.getInt16(i,Endian.little);sum+=v*v;}
      check(bytes.length>=2000&&math.sqrt(sum/(bytes.length~/2))>100,'Continuous audio across boundary $time');
    }
    final after=await File(source).readAsBytes();
    check(original.length==after.length,'Original source length');
    for(var i=0;i<original.length;i++){if(original[i]!=after[i])throw StateError('Source changed');}
    print('Long-video FFmpeg batch smoke checks passed');
  }finally{await dir.delete(recursive:true);}
}
