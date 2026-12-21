import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';

/// Snapshot metadata. Source media is never changed by a recovery store.
class RecoveryFileStamp {
  const RecoveryFileStamp(this.path,this.bytes,this.modifiedUs);
  final String path;
  final int bytes,modifiedUs;
  static Future<RecoveryFileStamp> capture(String path) async {
    final file=File(path);
    final stat=await file.stat();
    if(stat.type!=FileSystemEntityType.file||stat.size<=0)throw FileSystemException('Missing or empty media',path);
    return RecoveryFileStamp(path,stat.size,stat.modified.microsecondsSinceEpoch);
  }
  Map<String,dynamic> toJson()=>{'path':path,'bytes':bytes,'modifiedUs':modifiedUs};
  factory RecoveryFileStamp.fromJson(Map<String,dynamic> d){
    final stamp=RecoveryFileStamp(d['path'] as String,d['bytes'] as int,d['modifiedUs'] as int);
    if(stamp.path.isEmpty||stamp.bytes<=0)throw const FormatException('Invalid file stamp');
    return stamp;
  }
  Future<bool> matches()async{
    try{
      final actual=await capture(path);
      return actual.bytes==bytes&&actual.modifiedUs==modifiedUs;
    }catch(_){return false;}
  }
}
String recoveryKey(Object json)=>sha256.convert(utf8.encode(jsonEncode(json))).toString();
Future<String> recoveryDigest(File file)async=>(await sha256.bind(file.openRead()).first).toString();
bool validRecoveryKey(String key)=>RegExp(r'^[a-f0-9]{64}$').hasMatch(key);

/// Serialized by the caller and atomically replaced on Android/Linux.
Future<void> writeRecoveryJson(File file,Object value)async{
  final payload=jsonEncode(value);
  await file.parent.create(recursive:true);
  final temp=File('${file.path}.tmp');
  try{await temp.writeAsString(payload,flush:true);await temp.rename(file.path);}
  finally{if(await temp.exists())await temp.delete();}
}
Future<Map<String,dynamic>> readRecoveryJson(File file)async{
  if(await file.length()>1024*1024)throw const FormatException('Oversized recovery metadata');
  final value=jsonDecode(await file.readAsString());
  if(value is! Map<String,dynamic>)throw const FormatException('Invalid recovery metadata');
  return value;
}
