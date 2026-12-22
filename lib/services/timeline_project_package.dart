import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';
import 'multitrack_timeline.dart';
import 'media_intake_policy.dart';
import 'timeline_preview_cache.dart';
import 'recovery_files.dart';
import 'studio_draft_store.dart';

/// Local, streaming project container. No executable content, archive paths,
/// external URLs, or extraction by user-supplied filenames. Versioned binary
/// header + bounded JSON manifest + raw original media in indexed slots.
class TimelineProjectPackage {
  static const magic='WECUTP1\n';
  static const extension='wecut';
  static const maxManifest=1024*1024;
  static const maxMediaBytes=2*1024*1024*1024;
  static const maxAssets=13; // source anchor + at most 12 clips
  static String nameFor(StudioDraft d){
    final name=d.data['projectName'];
    if(name is String){try{return normalizeName(name);}catch(_){}}
    final base=p.basenameWithoutExtension(d.source.path).trim().replaceAll(RegExp(r'[\x00-\x1f\x7f]'),' ');
    return base.isEmpty?'مشروع فيديو':base.length>80?base.substring(0,80):base;
  }
  static String normalizeName(String value){
    final n=value.trim();
    if(n.isEmpty||n.length>80||n.contains(RegExp(r'[\x00-\x1f\x7f]')))throw const FormatException('اسم المشروع غير صالح (حتى 80 حرفًا).');
    return n;
  }
  static String _id(int i)=>'asset:$i';
  static Map<String,dynamic> _remap(Map<String,dynamic> input,Map<String,String> mapping){
    final data=jsonDecode(jsonEncode(input)) as Map<String,dynamic>;
    final project=TimelineProject.fromJson(data['project'] as Map<String,dynamic>);
    final clips=(data['project'] as Map)['clips'] as List;
    for(final c in clips){
      final m=c as Map;
      final mapped=mapping[m['file']];
      if(mapped==null)throw const FormatException('Unknown project media reference');
      m['file']=mapped;
    }
    data['project']=TimelineProject.fromJson(data['project'] as Map<String,dynamic>).toJson();
    draftInt(data['playhead'],0,project.duration);
    if(data['snap'] is! bool||![1,2,4,8].contains(data['zoom']))throw const FormatException('Invalid editor settings');
    if(data['selected']!=null&&data['selected'] is! String)throw const FormatException('Invalid selection');
    TimelinePreviewMode.values.byName((data['previewMode']??'automatic') as String);
    if(data['projectName']!=null)data['projectName']=normalizeName(data['projectName'] as String);
    // Only known editor settings may cross the package boundary.
    return {for(final k in ['project','playhead','selected','snap','zoom','previewMode','projectName'])if(data.containsKey(k))k:data[k]};
  }
  static Future<File> write(StudioDraft draft,Directory outputRoot,{void Function(double)? progress})async{
    if(draft.kind!=StudioDraftKind.timeline||!await draft.filesAvailable())throw StateError('ملفات المشروع مفقودة أو تغيّرت.');
    final stamps=[draft.source,...draft.assets];
    if(stamps.length>maxAssets||stamps.map((s)=>s.path).toSet().length!=stamps.length)throw const FormatException('Invalid asset inventory');
    final total=stamps.fold<int>(0,(a,b)=>a+b.bytes);
    if(total<=0||total>maxMediaBytes)throw const FormatException('حجم وسائط المشروع يتجاوز 2 GiB.');
    final mapping={for(var i=0;i<stamps.length;i++)stamps[i].path:_id(i)};
    final data=_remap({...draft.data,'projectName':nameFor(draft)},mapping);
    final assets=<Map<String,dynamic>>[];
    var done=0;
    for(var i=0;i<stamps.length;i++){
      final s=stamps[i],file=File(s.path);
      final ext=await MediaIntakePolicy.inspect(file);
      final hash=await recoveryDigest(file);
      if(!await s.matches())throw StateError('تغير ملف أثناء تجهيز الحزمة.');
      assets.add({'id':_id(i),'ext':'.$ext','bytes':s.bytes,'sha256':hash});
      done+=s.bytes;progress?.call(.2*done/total);
    }
    final manifest=utf8.encode(jsonEncode({'version':1,'kind':'timeline','source':_id(0),'data':data,'assets':assets}));
    if(manifest.length>maxManifest)throw const FormatException('Oversized manifest');
    await outputRoot.create(recursive:true);
    final dir=await outputRoot.createTemp('package-');
    final file=File(p.join(dir.path,'WE-CUT.wecut')),part=File('${file.path}.part');
    RandomAccessFile? out;
    try{
      out=await part.open(mode:FileMode.write);
      await out.writeFrom(ascii.encode(magic));
      final length=ByteData(4)..setUint32(0,manifest.length,Endian.big);
      await out.writeFrom(length.buffer.asUint8List());await out.writeFrom(manifest);
      done=0;
      for(final s in stamps){
        final input=await File(s.path).open();
        var remaining=s.bytes;
        try{
          while(remaining>0){
            final chunk=await input.read(remaining>1024*1024?1024*1024:remaining);
            if(chunk.isEmpty)throw const FormatException('Truncated source media');
            await out.writeFrom(chunk);remaining-=chunk.length;done+=chunk.length;progress?.call(.2+.7*done/total);
          }
          if((await input.read(1)).isNotEmpty)throw const FormatException('Source grew during export');
        }finally{await input.close();}
        if(!await s.matches())throw StateError('تغير ملف أثناء نسخ الحزمة.');
      }
      await out.flush();await out.close();out=null;
      // Verify the actual generated bytes against the manifest, not merely the source metadata.
      final reader=await part.open();
      try{
        await reader.setPosition(magic.length+4+manifest.length);
        for(final a in assets){
          final begin=await reader.position(),end=begin+(a['bytes'] as int);
          final hash=await recoveryDigestRange(part,begin,end);
          if(hash!=a['sha256'])throw const FormatException('Package media digest mismatch');
          await reader.setPosition(end);
        }
        if(await reader.position()!=await reader.length())throw const FormatException('Package length mismatch');
      }finally{await reader.close();}
      final result=await part.rename(file.path);progress?.call(1);return result;
    }catch(_){if(out!=null)await out.close();await dir.delete(recursive:true);rethrow;}
  }

  static Future<String> recoveryDigestRange(File f,int start,int end) async{
    // Hash via a bounded streaming segment; no full media in memory.
    return (await sha256.bind(f.openRead(start,end)).first).toString();
  }

  static Future<StudioDraft> read(File package,Directory mediaRoot,StudioDraftStore store,{void Function(double)? progress})async{
    final size=await package.length();
    if(size<=magic.length+4||size>maxMediaBytes+maxManifest+magic.length+4)throw const FormatException('حجم الحزمة غير صالح.');
    final input=await package.open();
    Directory? dir;
    var published=false;
    try{
      if(ascii.decode(await input.read(magic.length))!=magic)throw const FormatException('نوع الحزمة غير معروف.');
      final prefix=await input.read(4);
      if(prefix.length!=4)throw const FormatException('Missing manifest length');
      final length=ByteData.sublistView(prefix).getUint32(0,Endian.big);
      if(length<=0||length>maxManifest||length>size-magic.length-4)throw const FormatException('Invalid manifest length');
      final raw=await input.read(length);
      if(raw.length!=length)throw const FormatException('Truncated manifest');
      final j=jsonDecode(utf8.decode(raw)) as Map<String,dynamic>;
      if(j['version']!=1||j['kind']!='timeline'||j['source']!=_id(0))throw const FormatException('Unsupported package version');
      final a=j['assets'] as List;
      if(a.isEmpty||a.length>maxAssets)throw const FormatException('Wrong asset count');
      var total=0;
      for(var i=0;i<a.length;i++){
        final m=a[i] as Map;
        if(m['id']!=_id(i)||m['ext'] is! String||!RegExp(r'^\.[a-z0-9]{1,10}$').hasMatch(m['ext'] as String)||
          m['bytes'] is! int||(m['bytes'] as int)<=0||m['sha256'] is! String||!validRecoveryKey(m['sha256'] as String)){
          throw const FormatException('Invalid asset manifest');
        }
        total+=m['bytes'] as int;
        if(total>maxMediaBytes)throw const FormatException('Package too large');
      }
      if(size!=magic.length+4+length+total)throw const FormatException('حزمة ناقصة أو تحتوي بيانات زائدة.');
      final data=j['data'] as Map<String,dynamic>;
      final ids={for(var i=0;i<a.length;i++)_id(i):_id(i)};
      final clean=_remap(data,ids);
      normalizeName(clean['projectName'] as String);
      final referenced=studioAssetPaths(StudioDraftKind.timeline,clean)..add(_id(0));
      if(referenced.length!=ids.length||!referenced.containsAll(ids.keys))throw const FormatException('Invalid asset inventory');
      await mediaRoot.create(recursive:true);
      dir=await mediaRoot.createTemp('project-');
      final paths=<String,String>{};
      var done=0;
      for(var i=0;i<a.length;i++){
        final m=a[i] as Map,asset=File(p.join(dir.path,'media-$i${m['ext']}'));
        paths[_id(i)]=asset.path;
        var remaining=m['bytes'] as int;
        final out=await asset.open(mode:FileMode.write);
        try{
          while(remaining>0){
            final chunk=await input.read(remaining>1024*1024?1024*1024:remaining);
            if(chunk.isEmpty)throw const FormatException('Truncated asset');
            await out.writeFrom(chunk);remaining-=chunk.length;done+=chunk.length;progress?.call(.9*done/total);
          }
          await out.flush();
        }finally{await out.close();}
        if(await recoveryDigest(asset)!=m['sha256'])throw const FormatException('وسائط الحزمة تالفة أو لم يكتمل نقلها.');
        final ext=await MediaIntakePolicy.inspect(asset);
        if(p.extension(asset.path)!='.$ext')paths[_id(i)]=(await asset.rename(p.join(dir.path,'media-$i.$ext'))).path;
      }
      if((await input.read(1)).isNotEmpty)throw const FormatException('Unexpected trailing bytes');
      final remapped=_remap(clean,paths),source=await RecoveryFileStamp.capture(paths[_id(0)]!);
      await store.save(StudioDraftKind.timeline,source,remapped,studioAssetPaths(StudioDraftKind.timeline,remapped).toList());
      published=true;
      final restored=await store.load(StudioDraftKind.timeline,source.path);
      if(restored==null)throw StateError('Imported project not found');
      progress?.call(1);return restored;
    }finally{
      await input.close();
      if(!published&&dir!=null)await dir.delete(recursive:true);
    }
  }
}
