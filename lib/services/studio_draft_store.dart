import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'recovery_files.dart';

enum StudioDraftKind {layers,smart,person,timeline}

Set<String> studioAssetPaths(StudioDraftKind kind,Map<String,dynamic> data){
  final paths=<String>{};
  void include(Object? value){if(value!=null){if(value is! String||value.isEmpty)throw const FormatException('Invalid asset path');paths.add(value);}}
  switch(kind){
    case StudioDraftKind.layers:
      for(final v in data['visuals'] as List){include((v as Map)['file']);}
      for(final a in data['audio'] as List){include((a as Map)['file']);}
      break;
    case StudioDraftKind.smart:include(data['background']);break;
    case StudioDraftKind.person:include(data['image']);break;
    case StudioDraftKind.timeline:
      for(final c in (data['project'] as Map)['clips'] as List){include((c as Map)['file']);}
      break;
  }
  return paths;
}

class StudioDraft {
  const StudioDraft(this.id,this.kind,this.source,this.assets,this.updatedAt,this.data);
  final String id;
  final StudioDraftKind kind;
  final RecoveryFileStamp source;
  final List<RecoveryFileStamp> assets;
  final DateTime updatedAt;
  final Map<String,dynamic> data;
  Map<String,dynamic> toJson()=>{'version':1,'id':id,'kind':kind.name,'source':source.toJson(),
    'assets':assets.map((a)=>a.toJson()).toList(),'updatedAt':updatedAt.toUtc().toIso8601String(),'data':data};
  factory StudioDraft.fromJson(Map<String,dynamic> d){
    if(d['version']!=1||d['id'] is! String||!validRecoveryKey(d['id'] as String))throw const FormatException('Invalid draft');
    final kind=StudioDraftKind.values.byName(d['kind'] as String);
    final source=RecoveryFileStamp.fromJson(d['source'] as Map<String,dynamic>);
    final assets=(d['assets'] as List).map((a)=>RecoveryFileStamp.fromJson(a as Map<String,dynamic>)).toList();
    if(assets.length>12||StudioDraftStore.idFor(kind,source.path)!=d['id'])throw const FormatException('Invalid draft source');
    final data=d['data'] as Map<String,dynamic>;
    final expected=studioAssetPaths(kind,data)..remove(source.path);
    if(expected.length!=assets.length||!expected.containsAll(assets.map((a)=>a.path)))throw const FormatException('Draft asset inventory mismatch');
    return StudioDraft(d['id'] as String,kind,source,assets,DateTime.parse(d['updatedAt'] as String),data);
  }
  Future<bool> filesAvailable()async{
    if(!await source.matches())return false;
    for(final asset in assets){if(!await asset.matches())return false;}
    return true;
  }
}
class StudioDraftListing {
  const StudioDraftListing(this.drafts,this.unreadable);
  final List<StudioDraft> drafts;
  final int unreadable;
}
class StudioDraftStore {
  StudioDraftStore(this.root);
  final Directory root;
  static Future<void> _pending=Future.value();
  static String idFor(StudioDraftKind kind,String path)=>recoveryKey([kind.name,path]);
  File _file(String id){
    if(!validRecoveryKey(id))throw const FormatException('Invalid draft ID');
    return File(p.join(root.path,'$id.json'));
  }
  File _backup(String id)=>File('${_file(id).path}.bak');
  Future<StudioDraft> _read(File file)async=>StudioDraft.fromJson(await readRecoveryJson(file));
  Future<StudioDraft> _readWithBackup(String id)async{
    StudioDraft? draft;
    try{draft=await _read(_file(id));}catch(_){draft=await _read(_backup(id));}
    if(draft.id!=id)throw const FormatException('Wrong draft identity');
    return draft;
  }
  Future<void> _publish(StudioDraft draft)async{
    final file=_file(draft.id);
    // Keep the last parseable snapshot before atomically replacing it.
    if(await file.exists()){
      StudioDraft? previous;
      try{previous=await _read(file);}catch(_){}
      if(previous!=null)await writeRecoveryJson(_backup(draft.id),previous.toJson());
    }
    await writeRecoveryJson(file,draft.toJson());
  }
  Future<StudioDraft?> load(StudioDraftKind kind,String source)async{
    await _pending;
    final file=_file(idFor(kind,source));
    return await file.exists()||await _backup(idFor(kind,source)).exists()?await _readWithBackup(idFor(kind,source)):null;
  }
  Future<void> save(StudioDraftKind kind,RecoveryFileStamp source,Map<String,dynamic> data,List<String> assetPaths){
    // Capture payload before any asynchronous work or subsequent editor change.
    final payload=jsonDecode(jsonEncode(data)) as Map<String,dynamic>;
    final paths=assetPaths.toSet().where((a)=>a!=source.path).toList();
    final expected=studioAssetPaths(kind,payload)..remove(source.path);
    if(paths.length>12||expected.length!=paths.length||!expected.containsAll(paths))throw const FormatException('Draft asset inventory mismatch');
    final id=idFor(kind,source.path);
    final write=_pending.then((_)async{
      if(!await source.matches())throw StateError('Source changed; draft not overwritten');
      final assets=<RecoveryFileStamp>[];
      for(final path in paths){assets.add(await RecoveryFileStamp.capture(path));}
      final draft=StudioDraft(id,kind,source,assets,DateTime.now().toUtc(),payload);
      await _publish(draft);
    });
    _pending=write.then<void>((_) {},onError:(Object _,StackTrace __){});
    return write;
  }
  Future<StudioDraftListing> list()async{
    await _pending;
    if(!await root.exists())return const StudioDraftListing([],0);
    final drafts=<StudioDraft>[];
    var unreadable=0;
    await for(final item in root.list(followLinks:false)){
      if(item is! File||!item.path.endsWith('.json'))continue;
      try{
        final id=p.basenameWithoutExtension(item.path);
        if(!validRecoveryKey(id))throw const FormatException('Wrong draft name');
        StudioDraft draft;
        try{draft=await _read(item);}catch(_){draft=await _readWithBackup(id);unreadable++;}
        if(_file(draft.id).path!=item.path)throw const FormatException('Wrong draft name');
        drafts.add(draft);
      }catch(_){unreadable++;}
    }
    drafts.sort((a,b)=>b.updatedAt.compareTo(a.updatedAt));
    return StudioDraftListing(drafts,unreadable);
  }
  Future<void> renameTimeline(String id,String name){
    final n=name.trim();
    if(n.isEmpty||n.length>80||n.contains(RegExp(r'[\x00-\x1f\x7f]')))throw const FormatException('Invalid project name');
    final operation=_pending.then((_)async{
      final old=await _readWithBackup(id);
      if(old.kind!=StudioDraftKind.timeline||old.id!=id)throw const FormatException('Not a timeline project');
      await _publish(StudioDraft(old.id,old.kind,old.source,old.assets,DateTime.now().toUtc(),{...old.data,'projectName':n}));
    });
    _pending=operation.then<void>((_) {},onError:(Object _,StackTrace __){});
    return operation;
  }
  Future<void> delete(String id){
    final file=_file(id);
    final operation=_pending.then((_)async{if(await _backup(id).exists())await _backup(id).delete();if(await file.exists())await file.delete();});
    _pending=operation.then<void>((_) {},onError:(Object _,StackTrace __){});
    return operation;
  }
}

/// Strict helpers for restoring editor snapshots.
double draftNumber(Object? v,double min,double max){
  if(v is! num||!v.isFinite||v<min||v>max)throw const FormatException('Invalid numeric setting');
  return v.toDouble();
}
int draftInt(Object? v,int min,int max){
  if(v is! int||v<min||v>max)throw const FormatException('Invalid integer setting');
  return v;
}
String draftString(Object? value,{int max=4096}){
  if(value is! String||value.isEmpty||value.length>max)throw const FormatException('Invalid text setting');
  return value;
}
