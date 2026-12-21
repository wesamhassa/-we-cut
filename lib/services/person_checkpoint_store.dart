import 'dart:io';
import 'package:path/path.dart' as p;
import 'person_isolation_plan.dart';
import 'recovery_files.dart';

class PersonCheckpointInfo {
  const PersonCheckpointInfo(this.id,this.plan,this.completed,this.updatedAt,this.bytes);
  final String id;
  final PersonIsolationPlan plan;
  final int completed,bytes;
  final DateTime updatedAt;
}
class PersonCheckpointListing {
  const PersonCheckpointListing(this.jobs,this.unreadable);
  final List<PersonCheckpointInfo> jobs;
  final int unreadable;
}
class PersonCheckpointStore {
  PersonCheckpointStore(this.root);
  final Directory root;
  // No concurrent processing or deletion of the same checkpoint in this process.
  static final _active=<String>{};
  static const version=1,modelRevision='mediapipe-selfie-191ac952-mask-v1';
  Directory _dir(String id){
    if(!validRecoveryKey(id))throw const FormatException('Invalid checkpoint ID');
    return Directory(p.join(root.path,id));
  }
  File _meta(Directory dir)=>File(p.join(dir.path,'checkpoint.json'));

  Future<PersonCheckpointLease> open(PersonIsolationPlan plan,{String? expectedId})async{
    plan.validate();
    if(plan.preview)throw const FormatException('Preview is not resumable');
    final source=await RecoveryFileStamp.capture(plan.source);
    final sourceHash=await recoveryDigest(File(source.path));
    final bg=plan.background==PersonBackground.image?await RecoveryFileStamp.capture(plan.backgroundImage!):null;
    final bgHash=bg==null?null:await recoveryDigest(File(bg.path));
    if(!await source.matches()||(bg!=null&&!await bg.matches()))throw StateError('Source changed during verification');
    final id=recoveryKey({'version':version,'model':modelRevision,'plan':plan.toJson(),'sourceSha':sourceHash,'backgroundSha':bgHash});
    if(expectedId!=null&&id!=expectedId)throw StateError('تغيّر المصدر أو إعدادات المعالجة؛ لا يمكن استئناف هذه المهمة.');
    final dir=_dir(id);
    final activeKey=dir.absolute.path;
    if(!_active.add(activeKey))throw StateError('Checkpoint is active');
    final lease=PersonCheckpointLease._(this,dir,id,plan,source,bg,sourceHash,bgHash,activeKey);
    try{await lease._restore();return lease;}
    catch(_){await lease.close();rethrow;}
  }

  Future<PersonCheckpointListing> list()async{
    if(!await root.exists())return const PersonCheckpointListing([],0);
    final jobs=<PersonCheckpointInfo>[];
    var unreadable=0;
    await for(final item in root.list(followLinks:false)){
      if(item is! Directory||!validRecoveryKey(p.basename(item.path)))continue;
      try{
        final d=await readRecoveryJson(_meta(item));
        final id=p.basename(item.path);
        if(d['version']!=version||d['id']!=id||d['model']!=modelRevision)throw const FormatException('Unknown checkpoint');
        final plan=PersonIsolationPlan.fromJson(d['plan'] as Map<String,dynamic>);
        final records=d['records'] as List;
        if(plan.preview||records.length>plan.batches.length)throw const FormatException('Invalid records');
        var bytes=0;
        for(final r in records){
          if(r is! Map||r['bytes'] is! int||(r['bytes'] as int)<=0)throw const FormatException('Invalid archive size');
          bytes+=r['bytes'] as int;
        }
        if(records.isNotEmpty)jobs.add(PersonCheckpointInfo(id,plan,records.length,DateTime.parse(d['updatedAt'] as String),bytes));
      }catch(_){unreadable++;}
    }
    jobs.sort((a,b)=>b.updatedAt.compareTo(a.updatedAt));
    return PersonCheckpointListing(jobs,unreadable);
  }
  Future<void> discard(String id)async{
    final dir=_dir(id),key=dir.absolute.path;
    if(!_active.add(key))throw StateError('المعالجة جارية؛ لا يمكن حذف نقطة الاستئناف.');
    try{
      if(await FileSystemEntity.type(dir.path,followLinks:false)==FileSystemEntityType.directory)await dir.delete(recursive:true);
    }finally{_active.remove(key);}
  }
}

class PersonCheckpointLease {
  PersonCheckpointLease._(this._store,this.directory,this.id,this.plan,this._source,this._background,this._sourceHash,this._bgHash,this._activeKey);
  final PersonCheckpointStore _store;
  final Directory directory;
  final String id,_sourceHash,_activeKey;
  final String? _bgHash;
  final PersonIsolationPlan plan;
  final RecoveryFileStamp _source;
  final RecoveryFileStamp? _background;
  final _records=<Map<String,dynamic>>[];
  bool _closed=false;
  int get completed=>_records.length;
  File archive(PersonMaskBatch batch)=>File(p.join(directory.path,batch.fileName));
  File temporaryArchive(PersonMaskBatch batch)=>File('${archive(batch).path}.part');
  File get manifest=>File(p.join(directory.path,'masks.ffconcat'));
  void _requireOpen(){if(_closed)throw StateError('Checkpoint closed');}
  Future<void> verifySources()async{
    _requireOpen();
    if(!await _source.matches()||(_background!=null&&!await _background.matches())){
      throw StateError('تغيّر أحد ملفات المصدر أثناء المعالجة.');
    }
  }
  Future<void> _save()async{
    await writeRecoveryJson(_store._meta(directory),{
      'version':PersonCheckpointStore.version,'model':PersonCheckpointStore.modelRevision,'id':id,
      'plan':plan.toJson(),'sourceSha':_sourceHash,'backgroundSha':_bgHash,
      'updatedAt':DateTime.now().toUtc().toIso8601String(),'records':_records,
    });
  }
  Future<void> _restore()async{
    if(await FileSystemEntity.type(directory.path,followLinks:false)==FileSystemEntityType.link)throw StateError('Invalid checkpoint directory');
    await directory.create(recursive:true);
    final existing=_store._meta(directory);
    if(await existing.exists()){
      try{
        final d=await readRecoveryJson(existing);
        if(d['version']!=PersonCheckpointStore.version||d['model']!=PersonCheckpointStore.modelRevision||
          d['id']!=id||d['sourceSha']!=_sourceHash||d['backgroundSha']!=_bgHash||
          recoveryKey(d['plan'])!=recoveryKey(plan.toJson()))throw const FormatException('Different checkpoint');
        final records=d['records'] as List;
        for(var i=0;i<records.length&&i<plan.batches.length;i++){
          final r=records[i];
          if(r is! Map<String,dynamic>||r['index']!=i||r['bytes'] is! int||
            (r['bytes'] as int)<=0||r['sha'] is! String||!validRecoveryKey(r['sha'] as String))break;
          final f=archive(plan.batches[i]);
          if(await FileSystemEntity.type(f.path,followLinks:false)!=FileSystemEntityType.file||
             await f.length()!=r['bytes']||await recoveryDigest(f)!=r['sha'])break;
          _records.add(r);
        }
      }catch(_){_records.clear();}
    }
    // Only deterministic files owned by this job; retain verified prefix.
    for(final batch in plan.batches){
      final temp=temporaryArchive(batch);
      if(await temp.exists())await temp.delete();
      if(batch.index>=completed){
        final f=archive(batch);
        if(await f.exists())await f.delete();
      }
    }
    await _save();
  }
  /// Caller first verifies codec, duration and complete source mask.
  Future<void> commit(PersonMaskBatch batch)async{
    _requireOpen();
    if(batch.index!=completed||batch.index>=plan.batches.length||batch.offsetMs!=plan.batches[batch.index].offsetMs||
      batch.durationMs!=plan.batches[batch.index].durationMs)throw StateError('Out-of-order checkpoint');
    await verifySources();
    final temp=temporaryArchive(batch);
    final bytes=await temp.length();
    if(bytes<=0)throw const FormatException('Empty mask archive');
    final sha=await recoveryDigest(temp);
    await temp.rename(archive(batch).path);
    _records.add({'index':batch.index,'bytes':bytes,'sha':sha});
    try{await _save();}
    catch(_){_records.removeLast();rethrow;}
  }
  Future<void> writeManifest()async{
    _requireOpen();
    if(completed!=plan.batches.length)throw StateError('Incomplete checkpoint');
    await verifySources();
    await manifest.writeAsString(plan.maskManifest(),flush:true);
  }
  Future<void> close({bool finished=false})async{
    if(_closed)return;
    _closed=true;
    try{
      if(finished&&await directory.exists())await directory.delete(recursive:true);
      else for(final batch in plan.batches){final temp=temporaryArchive(batch);if(await temp.exists())await temp.delete();}
    }
    finally{PersonCheckpointStore._active.remove(_activeKey);}
  }
}
