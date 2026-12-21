import 'dart:convert';
import 'dart:io';
import '../lib/services/effects_plan.dart';

void check(bool ok,String message){if(!ok)throw StateError(message);}
void rejects(void Function() fn,String label){
  var rejected=false;try{fn();}on FormatException{rejected=true;}
  check(rejected,label);
}
Future<void> run(String program,List<String> args)async{
  final result=await Process.run(program,args);
  if(result.exitCode!=0)throw StateError('$program failed: ${result.stderr}');
}
Future<Map<String,dynamic>> probe(String path)async{
  final result=await Process.run('ffprobe',['-v','error','-show_streams','-show_format','-of','json',path]);
  if(result.exitCode!=0)throw StateError('Probe failed');
  return jsonDecode(result.stdout as String) as Map<String,dynamic>;
}
Future<double> chromaDeviation(String file,String time)async{
  final r=await Process.run('ffmpeg',['-v','error','-ss',time,'-i',file,'-frames:v','1','-pix_fmt','yuv420p','-f','rawvideo','pipe:1'],stdoutEncoding:null);
  if(r.exitCode!=0)throw StateError('Frame decode failed');
  final data=r.stdout as List<int>, luma=320*180;
  check(data.length==luma*3~/2,'Frame size');
  return data.skip(luma).fold<int>(0,(sum,v)=>sum+(v-128).abs())/(data.length-luma);
}
Future<void> main(List<String> args)async{
  final steps=[const VideoEffectStep(VideoEffectKind.warm,strength:40),
    const VideoEffectStep(VideoEffectKind.monochrome,strength:100,startMs:1000,endMs:3000)];
  final effect=VideoEffectPlan(source:'a path.mp4',sourceMs:10000,steps:steps,previewStartMs:500);
  final command=effect.arguments('out path.mp4');
  final filter=command[command.indexOf('-vf')+1];
  check(filter.indexOf('colorbalance')<filter.indexOf('hue'),'Stack order');
  check(filter.contains("gte(t+0.500,1.000)*lt(t+0.500,3.000)"),'Preview source time');
  check(effect.durationMs==8000&&command.contains('a path.mp4'),'Preview duration/path');
  rejects(()=>effect.arguments('a path.mp4'),'Source overwrite');
  rejects(()=>VideoEffectPlan(source:'a',sourceMs:1000,steps:[const VideoEffectStep(VideoEffectKind.blur,strength:101)]).validate(),'Invalid strength');
  rejects(()=>VideoEffectPlan(source:'a',sourceMs:1000,steps:[const VideoEffectStep(VideoEffectKind.blur,startMs:0,endMs:2000)]).validate(),'Invalid range');
  final preset=EffectPreset('تجربة',steps);
  final restored=EffectPreset.fromJson(jsonDecode(jsonEncode(preset.toJson())));
  check(restored.steps.length==2&&restored.steps[0].kind==VideoEffectKind.warm&&restored.steps[1].startMs==null,'Safe preset round trip');
  rejects(()=>EffectPreset.fromJson({'name':'bad','steps':[{'id':'shell','strength':10}]}),'Preset cannot inject commands');
  const cut=TransitionSpec(TransitionKind.cut), fade=TransitionSpec(TransitionKind.fade,durationMs:500);
  final clips=[const TransitionClip('a',60,true),const TransitionClip('b',60,false),const TransitionClip('c',60,true)];
  final mixed=TransitionPlan(clips:clips,transitions:[cut,fade]);
  check(mixed.durationMs==5500,'Cut plus fade length');
  check(mixed.arguments('out').join(' ').contains('anullsrc'),'Silent clip audio padding');
  final long=TransitionPlan(clips:[const TransitionClip('a',300,true),const TransitionClip('b',300,true)],transitions:[fade]);
  final preview=long.previewAt(0);
  check(preview.clips.first.startFrame==240&&preview.outputFrames==105,'Boundary-only preview');
  rejects(()=>TransitionPlan(clips:[const TransitionClip('a',30,true),const TransitionClip('b',30,true),const TransitionClip('c',30,true)],
    transitions:[const TransitionSpec(TransitionKind.fade),const TransitionSpec(TransitionKind.fade)]).validate(),'Overlapping transitions');
  rejects(()=>mixed.arguments('b'),'Source overwrite');
  if(args.contains('--smoke')){
    final dir=await Directory.systemTemp.createTemp('wecut fx ');
    try{
      final paths=[for(var i=0;i<3;i++)'${dir.path}/source $i.mp4'];
      for(var i=0;i<3;i++){
        await run('ffmpeg',['-v','error','-y','-f','lavfi','-i','testsrc2=size=${320+i*80}x${180+i*40}:rate=${25+i*5}',
          if(i!=1)...['-f','lavfi','-i','sine=frequency=${440+i*110}:sample_rate=44100'],
          '-t','2','-c:v','libx264','-pix_fmt','yuv420p',if(i!=1)...['-c:a','aac'],paths[i]]);
      }
      final original=[for(final path in paths)await File(path).readAsBytes()];
      for(final kind in VideoEffectKind.values){
        final output='${dir.path}/fx_${kind.name}.mp4';
        final plan=VideoEffectPlan(source:paths.first,sourceMs:2000,
          steps:[VideoEffectStep(kind,startMs:600,endMs:1200)],previewStartMs:500,previewLengthMs:1000);
        await run('ffmpeg',['-v','error',...plan.arguments(output)]);
        check((await probe(output))['streams'].length==2,'Effect output ${kind.name}');
      }
      final mono='${dir.path}/mono.mp4';
      await run('ffmpeg',['-v','error',...VideoEffectPlan(source:paths.first,sourceMs:2000,
        steps:[const VideoEffectStep(VideoEffectKind.monochrome,strength:100,startMs:0,endMs:1000)]).arguments(mono)]);
      check(await chromaDeviation(mono,'0.4')<3&&await chromaDeviation(mono,'1.4')>8,'Range really changes color only inside selection');
      Future<void> transition(List<TransitionKind> kinds)async{
        final plan=TransitionPlan(clips:[for(var i=0;i<=kinds.length;i++)TransitionClip(paths[i],60,i!=1)],
          transitions:kinds.map((k)=>TransitionSpec(k,durationMs:500)).toList(),width:320,height:180);
        final output='${dir.path}/${kinds.map((k)=>k.name).join("_")}.mp4';
        await run('ffmpeg',['-v','error',...plan.arguments(output)]);
        final data=await probe(output);
        final streams=data['streams'] as List;
        check(streams.any((s)=>s['codec_type']=='audio'),'Audio missing');
        check(streams.firstWhere((s)=>s['codec_type']=='video')['r_frame_rate']=='30/1','Output fps');
        final ms=double.parse(data['format']['duration'] as String)*1000;
        check((ms-plan.durationMs).abs()<250,'Transition duration $kinds: $ms');
      }
      for(final kind in TransitionKind.values){await transition([kind]);}
      await transition([TransitionKind.cut,TransitionKind.fade]);
      await transition([TransitionKind.fade,TransitionKind.cut]);
      await transition([TransitionKind.fade,TransitionKind.wipeLeft]);
      for(var i=0;i<paths.length;i++){
        final after=await File(paths[i]).readAsBytes();
        check(after.length==original[i].length,'Source length changed');
        for(var j=0;j<after.length;j++){check(after[j]==original[i][j],'Source changed');}
      }
      print('FFmpeg smoke: all 12 effects, 10 transitions, mixed sequences, range and source preservation passed.');
    }finally{await dir.delete(recursive:true);}
  }
  print('Effect stack and transition plan checks passed.');
}
