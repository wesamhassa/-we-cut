import 'dart:io';
import 'package:path/path.dart' as p;
import 'multitrack_timeline.dart';
import 'recovery_files.dart';

enum TimelinePreviewMode {
  automatic('تلقائي',540),economy('اقتصادي · 360',360),balanced('متوازن · 540',540),
  detail('دقيق · 720',720),direct('مباشر من الأصل',null);
  const TimelinePreviewMode(this.label,this.edge);
  final String label;
  final int? edge;
  TimelinePreviewMode resolve({required bool preferEconomy})=>this==automatic?
      (preferEconomy?economy:balanced):this;
  bool get useProxies=>this!=direct;
}

/// Full source paths + file size / modification time; inexpensive to verify.
/// Like the draft store, this metadata does not prove same-size/same-time
/// content equality. Cache files themselves are checksum-verified.
class TimelinePreviewIdentity {
  TimelinePreviewIdentity._(this.sources);
  final Map<String,RecoveryFileStamp> sources;
  static const engineRevision='timeline-preview-v2-audio-master';
  static Future<TimelinePreviewIdentity> capture(TimelineProject project)async{
    final paths=project.clips.map((c)=>c.file).toSet().toList()..sort();
    final result=<String,RecoveryFileStamp>{};
    for(final path in paths){result[path]=await RecoveryFileStamp.capture(path);}
    return TimelinePreviewIdentity._(Map.unmodifiable(result));
  }
  Future<void> verify()async{
    for(final stamp in sources.values){
      if(!await stamp.matches())throw StateError('تغيّر أحد ملفات المشروع؛ أعد فتحه قبل المعاينة.');
    }
  }
  String proxyKey(TimelineProxyRequest request){
    final source=sources[request.file];
    if(source==null)throw const FormatException('Unknown proxy source');
    request.validate();
    return recoveryKey({'engine':engineRevision,'type':'proxy','source':source.toJson(),'range':request.key});
  }
  String compositeKey(TimelineRenderPlan plan,{required bool useProxies}){
    if(!plan.preview)throw const FormatException('Only previews can be cached');
    return recoveryKey({'engine':engineRevision,'type':'composite','project':plan.project.toJson(),
      'width':plan.canvas.width,'height':plan.canvas.height,'start':plan.start,'frames':plan.frames,'proxy':useProxies,'audioBypass':plan.audioBypass,
      'sources':sources.values.map((s)=>s.toJson()).toList()});
  }
}

/// Exclusive in-process session for one private app cache directory.
/// Only deterministic cache-owned paths are removed, never source files.
class TimelinePreviewCache {
  TimelinePreviewCache(this.root,{this.maxBytes=192*1024*1024,this.maxEntries=48,this.maxAge=const Duration(days:7)});
  final Directory root;
  final int maxBytes,maxEntries;
  final Duration maxAge;
  static final _active=<String>{};
  Future<TimelinePreviewCacheSession> open()async{
    final key=p.normalize(root.absolute.path);
    if(!_active.add(key))throw StateError('ذاكرة المعاينة قيد الاستخدام.');
    final session=TimelinePreviewCacheSession._(this,key);
    try{
      if(await FileSystemEntity.type(root.path,followLinks:false)==FileSystemEntityType.link)throw StateError('Invalid cache root');
      await root.create(recursive:true);
      await session._cleanIncomplete();
      await session.prune();
      return session;
    }catch(_){TimelinePreviewCache._active.remove(key);rethrow;}
  }
}

class TimelinePreviewCacheSession {
  TimelinePreviewCacheSession._(this._cache,this._activeKey);
  final TimelinePreviewCache _cache;
  final String _activeKey;
  final _protected=<String>{};
  bool _closed=false;
  static final _owned=RegExp(r'^([a-f0-9]{64})\.(mp4|json|part\.mp4|json\.tmp)$');
  void _check(String key){
    if(_closed)throw StateError('Closed preview cache');
    if(!validRecoveryKey(key))throw const FormatException('Invalid cache key');
  }
  File _media(String key)=>File(p.join(_cache.root.path,'$key.mp4'));
  File _metadata(String key)=>File(p.join(_cache.root.path,'$key.json'));
  File part(String key){_check(key);return File(p.join(_cache.root.path,'$key.part.mp4'));}
  Future<void> _delete(File file)async{
    // Delete links themselves, never follow them.
    final type=await FileSystemEntity.type(file.path,followLinks:false);
    if(type==FileSystemEntityType.file){await file.delete();}
    else if(type==FileSystemEntityType.link){await Link(file.path).delete();}
  }
  Future<void> _discard(String key)async{
    _protected.remove(key);
    await _delete(_metadata(key));await _delete(_media(key));await _delete(part(key));
  }
  Future<void> _cleanIncomplete()async{
    await for(final entity in _cache.root.list(followLinks:false)){
      final match=_owned.firstMatch(p.basename(entity.path));
      if(match==null||entity is Directory)continue;
      final key=match.group(1)!,suffix=match.group(2)!;
      if(suffix=='part.mp4'||suffix=='json.tmp'||entity is Link){await _delete(File(entity.path));continue;}
      if(suffix=='mp4'&&!await _metadata(key).exists()||suffix=='json'&&!await _media(key).exists()){
        await _delete(File(entity.path));
      }
    }
  }
  Future<File?> lookup(String key)async{
    _check(key);
    final file=_media(key),meta=_metadata(key);
    try{
      if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file||
        await FileSystemEntity.type(meta.path,followLinks:false)!=FileSystemEntityType.file){
        await _discard(key);return null;
      }
      final record=await readRecoveryJson(meta),stat=await file.stat();
      if(record['key']!=key||record['bytes']!=stat.size||stat.size<=0||stat.size>_cache.maxBytes||
        DateTime.now().difference(stat.modified)>_cache.maxAge||record['sha']!=await recoveryDigest(file)){
        await _discard(key);return null;
      }
      await file.setLastModified(DateTime.now());
      _protected.add(key);return file;
    }catch(_){try{await _discard(key);}catch(_){}return null;}
  }
  /// Caller validates media before committing. Temporary files and metadata
  /// are published atomically; a process kill leaves at most an orphan.
  Future<File> publish(String key)async{
    _check(key);
    final tmp=part(key);
    if(await FileSystemEntity.type(tmp.path,followLinks:false)!=FileSystemEntityType.file)throw StateError('Missing preview part');
    final bytes=await tmp.length();
    if(bytes<=0||bytes>_cache.maxBytes)throw StateError('Preview cache budget exceeded');
    final sha=await recoveryDigest(tmp);
    // Enforce the total budget even when all existing entries are pinned.
    await _makeRoom(key,bytes);
    await _delete(_metadata(key));
    await _delete(_media(key));
    final file=await tmp.rename(_media(key).path);
    try{await writeRecoveryJson(_metadata(key),{'key':key,'bytes':bytes,'sha':sha});}
    catch(_){await _delete(file);rethrow;}
    _protected.add(key);
    // Keep in-use artifacts pinned until the renderer is done.
    await prune();
    return file;
  }
  void releasePins(){if(_closed)throw StateError('Closed preview cache');_protected.clear();}
  Future<void> _makeRoom(String incoming,int incomingBytes)async{
    final entries=<({String key,int bytes,DateTime accessed})>[];
    var used=incomingBytes,count=1;
    await for(final entity in _cache.root.list(followLinks:false)){
      if(entity is! File)continue;
      final m=_owned.firstMatch(p.basename(entity.path));
      if(m==null||m.group(2)!='mp4'||m.group(1)==incoming)continue;
      final stat=await entity.stat(),key=m.group(1)!;
      used+=stat.size;count++;entries.add((key:key,bytes:stat.size,accessed:stat.modified));
    }
    final pinned=entries.where((e)=>_protected.contains(e.key));
    if(pinned.fold<int>(incomingBytes,(n,e)=>n+e.bytes)>_cache.maxBytes||pinned.length+1>_cache.maxEntries)throw StateError('Preview cache capacity is reserved by active proxies');
    entries.sort((a,b)=>a.accessed.compareTo(b.accessed));
    for(final e in entries){
      if(used<=_cache.maxBytes&&count<=_cache.maxEntries)break;
      if(_protected.contains(e.key))continue;
      await _discard(e.key);used-=e.bytes;count--;
    }
    if(used>_cache.maxBytes||count>_cache.maxEntries)throw StateError('Preview cache capacity is reserved by active proxies');
  }
  Future<void> abort(String key)async{_check(key);await _delete(part(key));}
  Future<void> prune()async{
    final entries=<({String key,int bytes,DateTime accessed})>[];
    var bytes=0;
    await for(final entity in _cache.root.list(followLinks:false)){
      if(entity is! File)continue;
      final match=_owned.firstMatch(p.basename(entity.path));
      if(match==null||match.group(2)!='mp4')continue;
      final key=match.group(1)!,stat=await entity.stat();
      if(!_protected.contains(key)&&DateTime.now().difference(stat.modified)>_cache.maxAge){await _discard(key);continue;}
      entries.add((key:key,bytes:stat.size,accessed:stat.modified));bytes+=stat.size;
    }
    entries.sort((a,b)=>a.accessed.compareTo(b.accessed));
    var count=entries.length;
    for(final e in entries){
      if(bytes<=_cache.maxBytes&&count<=_cache.maxEntries)break;
      if(_protected.contains(e.key))continue;
      await _discard(e.key);bytes-=e.bytes;count--;
    }
  }
  Future<void> clear()async{
    if(_closed)throw StateError('Closed preview cache');
    if(_protected.isNotEmpty)throw StateError('Preview cache in use');
    await for(final entity in _cache.root.list(followLinks:false)){
      if(entity is Directory||_owned.firstMatch(p.basename(entity.path))==null)continue;
      await _delete(File(entity.path));
    }
  }
  Future<void> close()async{
    if(_closed)return;
    try{_protected.clear();await _cleanIncomplete();await prune();}
    finally{_closed=true;TimelinePreviewCache._active.remove(_activeKey);}
  }
}
