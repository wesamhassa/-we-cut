import 'dart:io';
import '../lib/services/mp4_layout.dart';
import '../lib/services/hybrid_export_policy.dart';
import '../lib/services/pro_export_plan.dart';

void check(bool yes,String m){if(!yes)throw StateError(m);}
ProExportPlan plan({bool video=true,String format='mp4',int bitrate=4500,int fps=0,int edge=0,
  int duration=5000,bool selection=false,int start=0,bool audio=true})=>ProExportPlan(
    video:video,format:format,durationMs:duration,hasAudio:audio,videoKbps:bitrate,
    fps:fps,maxEdge:edge,selection:selection,startMs:start);
Future<void> main()async{
  bool eligible(ProExportPlan p)=>HybridExportPolicy.eligible(p,android:true);
  check(eligible(plan()),'Whole explicit-bitrate original-size MP4 uses fast path');
  check(!HybridExportPolicy.eligible(plan(),android:false),'Non-Android remains FFmpeg');
  check(!eligible(plan(bitrate:0)),'CRF must not become hardware bitrate');
  check(!eligible(plan(format:'mov'))&&!eligible(plan(format:'mkv')),'Other video containers preserved');
  check(!eligible(plan(video:false,format:'mp3')),'Audio formats preserved');
  check(!eligible(plan(selection:true,start:1000)),'Accurate range stays in FFmpeg');
  check(!eligible(plan(fps:30)),'Forced FPS remains in FFmpeg');
  check(eligible(plan(edge:1280)) && eligible(plan(edge:854)),'Bounded downscale can use native route');
  check(!eligible(plan(selection:true,start:1000,edge:854)),'Trim plus scale stays software');
  check(HybridExportPolicy.validSoftwareOutput(plan(),durationMs:5100,hasVideo:true,hasAudio:true),'Software video accepted');
  check(!HybridExportPolicy.validSoftwareOutput(plan(),durationMs:5000,hasVideo:true,hasAudio:false),'Software missing audio rejected');
  check(!HybridExportPolicy.validSoftwareOutput(plan(),durationMs:3000,hasVideo:true,hasAudio:true),'Truncated software output rejected');
  check(HybridExportPolicy.validSoftwareOutput(plan(video:false,format:'mp3'),durationMs:4000,hasVideo:false,hasAudio:true),'Independent audio extraction duration allowed');
  check(!HybridExportPolicy.validSoftwareOutput(plan(video:false,format:'mp3'),durationMs:5000,hasVideo:true,hasAudio:true),'Unexpected video rejected');
  check(!eligible(plan(duration:500)),'Avoid startup overhead on very short videos');
  check(HybridExportPolicy.validOutput(plan(),durationMs:5050,hasVideo:true,hasAudio:true),'Valid output');
  check(!HybridExportPolicy.validOutput(plan(),durationMs:4000,hasVideo:true,hasAudio:true),'Wrong duration rejected');
  check(!HybridExportPolicy.validOutput(plan(),durationMs:5000,hasVideo:true,hasAudio:false),'Missing audio rejected');
  check(!HybridExportPolicy.validOutput(plan(),durationMs:5000,hasVideo:false,hasAudio:true),'Missing video rejected');
  final long=plan(edge:3840,duration:600000);
  for(final delta in [-11999,-6000,-501,501,11999]){
    check(!HybridExportPolicy.validSoftwareOutput(long,durationMs:600000+delta,hasVideo:true,hasAudio:true),'Long software duration drift');
    check(!HybridExportPolicy.validOutput(long,durationMs:600000+delta,hasVideo:true,hasAudio:true),'Long hardware duration drift');
  }
  check(HybridExportPolicy.validOutput(long,durationMs:600016,hasVideo:true,hasAudio:true),'Encoder padding');
  check(HybridExportPolicy.validSoftwareOutput(long,durationMs:599967,hasVideo:true,hasAudio:true),'One-frame rounding');
  check(HybridExportPolicy.nativeProgress(120)==.9,'Hardware progress capped');
  final base=HybridExportPolicy.nativeProgress(70);
  check(HybridExportPolicy.fallbackProgress(base,0)==base,'Fallback never resets progress');
  check((HybridExportPolicy.fallbackProgress(base,1)-.99).abs()<.000001,'Reserve success for verified output');
  final dir=await Directory.systemTemp.createTemp('wecut_faststart_');
  try{
    List<int> box(String type)=>[0,0,0,8,...type.codeUnits];
    final f=File('${dir.path}/fixture.mp4');
    await f.writeAsBytes([...box('ftyp'),...box('moov'),...box('mdat')]);
    check(await Mp4Layout.isFastStart(f),'Fast-start detected');
    await f.writeAsBytes([...box('ftyp'),...box('mdat'),...box('moov')]);
    check(!await Mp4Layout.isFastStart(f),'Tail moov requires remux');
    await f.writeAsBytes([0,0,0,255,...'moov'.codeUnits]);
    check(!await Mp4Layout.isFastStart(f),'Malformed length rejected');
  }finally{await dir.delete(recursive:true);}
  print('Hybrid route, unchanged settings, output validation, fast-start and fallback progress passed.');
}