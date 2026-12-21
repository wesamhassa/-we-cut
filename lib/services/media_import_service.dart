import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'media_intake_policy.dart';

class MediaImportService {
  static const String workspaceRootName = 'WE_CUT';

  static Future<Directory> getWorkspaceDirectory(String subFolder) async {
    if(!MediaIntakePolicy.validComponent(subFolder))throw const FormatException('Invalid workspace folder');
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, workspaceRootName, subFolder));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<bool> isInsideAppWorkspace(String filePath) async {
    if (filePath.trim().isEmpty) return false;
    final docs = await getApplicationDocumentsDirectory();
    final workspaceRoot = p.normalize(p.join(docs.path, workspaceRootName));
    try{
      final target=await File(filePath).resolveSymbolicLinks();
      final canonicalRoot=await Directory(workspaceRoot).resolveSymbolicLinks();
      return p.isWithin(canonicalRoot,target);
    }catch(_){return false;}
  }

  static Future<File> importPickedFile({
    required PlatformFile pickedFile,
    required String subFolder,
    required String prefix,
    required String fallbackExtension,
  }) async {
    if(!MediaIntakePolicy.validComponent(prefix))throw const FormatException('Invalid media prefix');
    if(pickedFile.size>MediaIntakePolicy.maxBytes)throw const FormatException('الحد الأقصى للملف 2 GiB.');
    final workspace=await getWorkspaceDirectory(subFolder);
    final dir=await workspace.createTemp('import-');
    final part=File(p.join(dir.path,'media.part'));
    try{
      Stream<List<int>>? stream;
      final path=pickedFile.path;
      if(path!=null&&path.isNotEmpty){
        final source=File(path);
        if(await source.exists()&&await source.length()>0){
          if(await source.length()>MediaIntakePolicy.maxBytes)throw const FormatException('الحد الأقصى 2 GiB.');
          stream=source.openRead();
        }
      }
      final bytes=pickedFile.bytes;
      stream??=bytes!=null&&bytes.isNotEmpty?Stream.value(bytes):pickedFile.readStream;
      if(stream==null)throw const FormatException('لم يوفر النظام ملفًا قابلًا للقراءة.');
      final writer=await part.open(mode:FileMode.write);
      var total=0;
      try{
        await for(final chunk in stream){
          total+=chunk.length;
          if(total>MediaIntakePolicy.maxBytes)throw const FormatException('الحد الأقصى 2 GiB.');
          await writer.writeFrom(chunk);
        }
        await writer.flush();
      }finally{await writer.close();}
      final ext=await MediaIntakePolicy.inspect(part,originalName:pickedFile.name,fallbackExtension:fallbackExtension);
      return await part.rename(p.join(dir.path,'${prefix}_${DateTime.now().microsecondsSinceEpoch}.$ext'));
    }catch(_){await dir.delete(recursive:true);rethrow;}
  }

  static Future<void> deleteFileSafely(String filePath) async {
    try {
      if (filePath.trim().isEmpty) return;
      final file = File(filePath);
      if (await isInsideAppWorkspace(filePath) && await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
