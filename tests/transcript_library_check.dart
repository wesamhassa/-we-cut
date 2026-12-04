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
 print('Project library checks passed');
 } finally {await dir.delete(recursive:true);}
}
