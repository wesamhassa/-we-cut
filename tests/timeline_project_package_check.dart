import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../lib/services/multitrack_timeline.dart';
import '../lib/services/timeline_audio_processing.dart';
import '../lib/services/effects_plan.dart';
import '../lib/services/studio_draft_store.dart';
import '../lib/services/recovery_files.dart';
import '../lib/services/timeline_project_package.dart';

void check(bool condition,String message){if(!condition)throw StateError(message);}
Future<void> reject(Future<dynamic> Function() f)async{try{await f();}catch(_){return;}throw StateError('Expected rejection');}
Future<void> main()async{
  final root=await Directory.systemTemp.createTemp('wecut-project-');
  try{
    final a=File(p.join(root.path,'source.mp4')),b=File(p.join(root.path,'sound.wav'));
    await a.writeAsBytes([...List<int>.from([0,0,0,24,102,116,121,112,105,115,111,109]),...List.generate(1024*1024+5,(i)=>i%251)],flush:true);
    await b.writeAsBytes([...ascii.encode('RIFF'),0,0,0,0,...ascii.encode('WAVE'),...List.generate(2988,(i)=>i%173)],flush:true);
    final source=await RecoveryFileStamp.capture(a.path);
    final aHash=await recoveryDigest(a),bHash=await recoveryDigest(b);
    final clip=TimelineClip(id:'video',file:a.path,label:'فيديو',track:TimelineTrack.video,sourceFrames:180,inFrame:0,outFrame:180,hasAudio:true,
      effect:VideoEffectKind.monochrome,audioSettings:const TimelineAudioSettings(noiseDb:9,compressor:true));
    final audio=TimelineClip(id:'audio',file:b.path,label:'صوت',track:TimelineTrack.audio1,sourceFrames:180,inFrame:0,outFrame:90,hasAudio:true,startFrame:30);
    final project=TimelineProject(clips:[clip,audio],titles:[const TimelineTitle(id:'title',text:'عنوان عربي',startFrame:0,endFrame:30)],
      master:const TimelineAudioMaster(target:TimelineLoudnessTarget.speech),aspect:TimelineAspect.portrait);
    final data=<String,dynamic>{'project':project.toJson(),'projectName':'المشروع الأول','playhead':30,'selected':'audio','snap':true,'zoom':2,'previewMode':'automatic'};
    final store=StudioDraftStore(Directory(p.join(root.path,'drafts')));
    await store.save(StudioDraftKind.timeline,source,data,[a.path,b.path]);
    await store.renameTimeline(StudioDraftStore.idFor(StudioDraftKind.timeline,a.path),'موعظة الجمعة');
    final saved=(await store.load(StudioDraftKind.timeline,a.path))!;
    check(saved.data['projectName']=='موعظة الجمعة'&&saved.data['playhead']==30,'Rename preserves edit');
    final exportDir=Directory(p.join(root.path,'exports'));
    final pkg=await TimelineProjectPackage.write(saved,exportDir);
    final packed=await pkg.readAsBytes(),header=TimelineProjectPackage.magic.length+4;
    final manifestLength=ByteData.sublistView(packed,TimelineProjectPackage.magic.length,header).getUint32(0,Endian.big);
    final manifest=jsonDecode(utf8.decode(packed.sublist(header,header+manifestLength))) as Map<String,dynamic>;
    check(!jsonEncode(manifest).contains(root.path),'No device paths in archive manifest');
    final destination=Directory(p.join(root.path,'imported')),other=StudioDraftStore(Directory(p.join(root.path,'other-drafts')));
    final first=await TimelineProjectPackage.read(pkg,destination,other);
    final second=await TimelineProjectPackage.read(pkg,destination,other);
    check(first.id!=second.id&&first.id!=saved.id,'Independent imports never overwrite existing project');
    final restored=TimelineProject.fromJson(first.data['project'] as Map<String,dynamic>);
    check(restored.master.target==TimelineLoudnessTarget.speech&&restored.clip('video').effect==VideoEffectKind.monochrome&&
      restored.clip('video').audioSettings.noiseDb==9&&restored.titles.single.text=='عنوان عربي'&&restored.aspect==TimelineAspect.portrait,'Full edit fidelity');
    check(await first.filesAvailable()&&await recoveryDigest(File(restored.clip('video').file))==aHash&&await recoveryDigest(File(restored.clip('audio').file))==bHash,'Bit perfect asset copies');
    check(await a.exists()&&await b.exists()&&await recoveryDigest(a)==aHash,'Source media untouched');
    final bad=File(p.join(root.path,'bad.wecut'));
    Future<void> badPackage(List<int> bytes)async{
      await bad.writeAsBytes(bytes,flush:true);
      final before=(await destination.list().toList()).length;
      await reject(()=>TimelineProjectPackage.read(bad,destination,other));
      check((await other.list()).drafts.length==2&&(await destination.list().toList()).length==before,'No partial project or assets after rejection');
    }
    await badPackage(packed.sublist(0,packed.length-1));
    final tampered=Uint8List.fromList(packed)..[packed.length-1]^=1;
    await badPackage(tampered);
    final hostile=jsonDecode(jsonEncode(manifest)) as Map<String,dynamic>;
    (hostile['assets'] as List).first['ext']='/../../escape';
    final raw=utf8.encode(jsonEncode(hostile));final bytes=ByteData(4)..setUint32(0,raw.length,Endian.big);
    await badPackage([...ascii.encode(TimelineProjectPackage.magic),...bytes.buffer.asUint8List(),...raw,...packed.sublist(header+manifestLength)]);
    final malicious=jsonDecode(jsonEncode(manifest)) as Map<String,dynamic>;
    (malicious['data']['project']['clips'] as List).first['file']='/etc/passwd';
    final mraw=utf8.encode(jsonEncode(malicious));final mlen=ByteData(4)..setUint32(0,mraw.length,Endian.big);
    await badPackage([...ascii.encode(TimelineProjectPackage.magic),...mlen.buffer.asUint8List(),...mraw,...packed.sublist(header+manifestLength)]);
    // Last complete save survives a corrupted latest JSON; no media deletion.
    final current=File(p.join(store.root.path,'${saved.id}.json'));
    await current.writeAsString('{broken',flush:true);
    final fallback=(await store.load(StudioDraftKind.timeline,a.path))!;
    check(fallback.data['projectName']=='المشروع الأول','Previous valid snapshot recovered');
    check((await store.list()).drafts.single.id==saved.id,'Backup is visible in library');
    await store.delete(saved.id);
    check(await store.load(StudioDraftKind.timeline,a.path)==null&&await a.exists()&&await b.exists(),'Delete removes both metadata generations only');
    print('Portable project roundtrip, media SHA-256, path isolation, corruption rejection, independent imports and backup recovery passed');
  }finally{await root.delete(recursive:true);}
}
