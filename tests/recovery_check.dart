import 'dart:io';
import 'package:path/path.dart' as p;
import '../lib/services/layer_render_plan.dart';
import '../lib/services/person_isolation_plan.dart';
import '../lib/services/person_checkpoint_store.dart';
import '../lib/services/studio_draft_store.dart';
import '../lib/services/recovery_files.dart';

void check(bool v,String message){if(!v)throw StateError(message);}
Future<void> rejects(Future<void> Function() action)async{
  try{await action();}catch(_){return;}
  throw StateError('Expected rejection');
}
PersonIsolationPlan plan(String source,{double threshold=.5})=>PersonIsolationPlan(source:source,sourceMs:18000,
  canvas:const LayerCanvas(320,180),hasAudio:true,startMs:0,durationMs:17400,threshold:threshold,background:PersonBackground.white);
Future<void> fakeCommit(PersonCheckpointLease lease,int index)async{
  final batch=lease.plan.batches[index];
  await lease.temporaryArchive(batch).writeAsBytes(List.generate(64,(i)=>(i+index)%256),flush:true);
  await lease.commit(batch);
}
Future<void> main(List<String> args)async{
  if(args.isNotEmpty&&args.first=='--child'){
    final dir=Directory(args[1]),source=p.join(dir.path,'source.mp4');
    final store=PersonCheckpointStore(Directory(p.join(dir.path,'jobs')));
    final lease=await store.open(plan(source));
    await fakeCommit(lease,0);
    await lease.temporaryArchive(lease.plan.batches[1]).writeAsBytes([1,2,3],flush:true);
    // Exit without close(), simulating process interruption after a durable commit.
    exit(0);
  }
  final dir=await Directory.systemTemp.createTemp('wecut_recovery_');
  try{
    final source=File(p.join(dir.path,'source.mp4')),asset=File(p.join(dir.path,'photo.png'));
    await source.writeAsBytes([1,2,3,4],flush:true);
    await asset.writeAsBytes([4,3,2,1],flush:true);
    final studio=StudioDraftStore(Directory(p.join(dir.path,'drafts')));
    final stamp=await RecoveryFileStamp.capture(source.path);
    final mutable=<String,dynamic>{'visuals':[{'file':asset.path,'text':null}],'audio':[],'value':1};
    final one=studio.save(StudioDraftKind.layers,stamp,mutable,[asset.path]);
    mutable['value']=2;
    await one;
    var saved=(await studio.load(StudioDraftKind.layers,source.path))!;
    check(saved.data['value']==1&&await saved.filesAvailable(),'Captured first snapshot atomically');
    await Future.wait([
      studio.save(StudioDraftKind.layers,stamp,{...mutable,'value':3},[asset.path]),
      studio.save(StudioDraftKind.layers,stamp,{...mutable,'value':4},[asset.path]),
    ]);
    saved=(await studio.load(StudioDraftKind.layers,source.path))!;
    check(saved.data['value']==4,'Serialized last edit wins');
    await rejects(()=>studio.save(StudioDraftKind.layers,stamp,mutable,[]));
    final reloaded=await StudioDraftStore(studio.root).list();
    check(reloaded.drafts.length==1&&reloaded.drafts.single.id==saved.id,'Draft list after reopening');
    await asset.writeAsBytes([8,9,10],flush:true);
    check(!await saved.filesAvailable(),'Changed asset prevents automatic restore');
    await studio.delete(saved.id);
    check(await source.exists()&&await asset.exists(),'Draft deletion never deletes media');

    final child=await Process.run(Platform.resolvedExecutable,['run',Platform.script.toFilePath(),'--child',dir.path]);
    check(child.exitCode==0,'Child process wrote checkpoint: ${child.stderr}');
    final store=PersonCheckpointStore(Directory(p.join(dir.path,'jobs')));
    final listing=await store.list();
    check(listing.jobs.length==1&&listing.jobs.single.completed==1,'Checkpoint visible after process exit');
    final id=listing.jobs.single.id;
    var lease=await store.open(plan(source.path),expectedId:id);
    check(lease.completed==1&&!await lease.temporaryArchive(lease.plan.batches[1]).exists(),'Verified prefix and removed incomplete write');
    await rejects(()=>store.discard(id));
    await rejects(()async{await store.open(plan(source.path));});
    await fakeCommit(lease,1);
    final archive=lease.archive(lease.plan.batches[1]);
    final bytes=await archive.readAsBytes();
    bytes[10]^=255;
    await archive.writeAsBytes(bytes,flush:true); // same size, different digest
    await lease.close();
    lease=await store.open(plan(source.path),expectedId:id);
    check(lease.completed==1&&!await archive.exists(),'Rejects corrupted archive and restarts at first bad batch');
    await fakeCommit(lease,1);
    await fakeCommit(lease,2);
    await lease.writeManifest();
    check(await lease.manifest.readAsString()==lease.plan.maskManifest(),'Complete manifest uses every archive in order');
    await lease.close();
    await rejects(()async{await store.open(plan(source.path,threshold:.6),expectedId:id);});
    final oldStamp=await source.lastModified();
    await source.writeAsBytes([4,3,2,1],flush:true);
    await source.setLastModified(oldStamp);
    await rejects(()async{await store.open(plan(source.path),expectedId:id);});
    check((await store.list()).jobs.single.id==id,'Old job preserved if source changes');
    await source.writeAsBytes([1,2,3,4],flush:true);
    lease=await store.open(plan(source.path),expectedId:id);
    check(lease.completed==3,'Restoring exact source contents allows resume');
    await lease.close(finished:true);
    check((await store.list()).jobs.isEmpty&&await source.exists(),'Successful completion removes archives only');
    print('Draft persistence, separate-process recovery, source and archive fingerprint tests passed');
    if(!args.contains('--smoke'))return;
    // Desktop integration with actual compressed masks and a normal renderer restart.
    final media=File(p.join(dir.path,'real.mp4'));
    Future<void> ff(List<String> values)async{
      final r=await Process.run('ffmpeg',['-hide_banner','-loglevel','error','-y',...values]);
      if(r.exitCode!=0)throw StateError(r.stderr.toString());
    }
    await ff(['-f','lavfi','-i','color=red:s=320x180:r=30:d=18','-f','lavfi','-i','sine=frequency=440:duration=18',
      '-c:v','libx264','-pix_fmt','yuv420p','-c:a','aac','-shortest',media.path]);
    final actual=plan(media.path);
    final realStore=PersonCheckpointStore(Directory(p.join(dir.path,'real_jobs')));
    var real=await realStore.open(actual);
    Future<void> compress(PersonCheckpointLease current,int index)async{
      final batch=actual.batches[index];
      final gray=File(p.join(dir.path,'gray.raw'));
      final bytes=List<int>.filled(actual.maskBytesFor(batch),index.isEven?255:0);
      await gray.writeAsBytes(bytes,flush:true);
      await ff(actual.maskCompressionArguments(batch,gray.path,current.temporaryArchive(batch).path));
      await current.commit(batch);
      await gray.delete();
    }
    await compress(real,0);
    final sha=await recoveryDigest(real.archive(actual.batches[0]));
    final realId=real.id;
    await real.close();
    real=await realStore.open(actual,expectedId:realId);
    check(real.completed==1&&await recoveryDigest(real.archive(actual.batches[0]))==sha,'Exact compressed mask reused');
    await compress(real,1);await compress(real,2);
    await real.writeManifest();
    final result=File(p.join(dir.path,'result.mp4'));
    await ff(actual.arguments(real.manifest.path,result.path,compressed:true));
    final probe=await Process.run('ffprobe',['-v','error','-show_entries','format=duration:stream=codec_type','-of','default=noprint_wrappers=1',result.path]);
    check(probe.exitCode==0&&probe.stdout.toString().contains('duration=17.400000')&&probe.stdout.toString().contains('codec_type=audio'),'Resumed output duration and audio');
    await real.close(finished:true);
    print('Resumed real mask archives rendered successfully');
  }finally{await dir.delete(recursive:true);}
}
