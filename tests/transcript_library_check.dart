import 'dart:io';
import '../lib/services/transcript_library.dart';
import '../lib/services/transcript_draft.dart';
Future<void> main() async {
 final dir=await Directory.systemTemp.createTemp('projects');
 try {
 final lib=TranscriptLibrary(dir);
 await lib.save('خطبة أولى',const TranscriptDraft(text:'أول',format:'txt',edited:true));
 await lib.save('خطبة ثانية',const TranscriptDraft(text:'ثان',format:'txt',edited:true));
 final items=await lib.list();
 if(items.length!=2 || !items.any((x)=>x.name=='خطبة أولى' && x.draft.text=='أول')) throw StateError('Project loss');
 await File(dir.path+'/broken.json').writeAsString('invalid');
 if((await lib.list()).length!=2) throw StateError('Corrupt project handling');
 final first=items.first;
 await lib.rename(first,'اسم جديد');
 final renamed=(await lib.list()).firstWhere((x)=>x.name=='اسم جديد');
 final backup=await lib.backup(renamed,Directory(dir.path+'/backups'));
 await lib.restore(backup);
 if((await lib.list()).where((x)=>x.name=='اسم جديد').length!=2) throw StateError('Backup restore');
 final audio=await File(dir.path+'/source.wav').writeAsBytes([1,2,3,4]);
 await lib.save('تسجيل',const TranscriptDraft(text:'نص',format:'txt',edited:true),audioPath:audio.path);
 final saved=(await lib.list()).firstWhere((x)=>x.name=='تسجيل');
 if(saved.audioPath==null || !await File(saved.audioPath!).exists()) throw StateError('Audio copy');
 await lib.remove(saved);
 if(await File(saved.audioPath!).exists() || !await audio.exists()) throw StateError('Unsafe removal');
 print('Project library checks passed');
 } finally {await dir.delete(recursive:true);}
}
