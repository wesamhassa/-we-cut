import 'dart:io';
import '../lib/services/transcript_draft.dart';
import '../lib/services/transcription_service.dart';
Future<void> main() async {
 final dir=await Directory.systemTemp.createTemp('draft_test');
 try {
 final file=File(dir.path+'/draft.json');
 if(await TranscriptDraft.load(file)!=null) throw StateError('Unexpected draft');
 final result=TranscriptionResult.fromJson({'text':'سلام','segments':[{'start':0,'end':1,'text':'سلام'}]});
 await TranscriptDraft(text:result.export('srt'),format:'srt',edited:false,result:result).save(file);
 final restored=await TranscriptDraft.load(file);
 if(restored?.result?.export('srt')!=result.export('srt')) throw StateError('Timing loss');
 await const TranscriptDraft(text:'تعديل',format:'txt',edited:true).save(file);
 if((await TranscriptDraft.load(file))?.text!='تعديل') throw StateError('Overwrite failed');
 if(await File(file.path+'.tmp').exists()) throw StateError('Temporary file remains');
 print('Draft persistence checks passed');
 } finally {await dir.delete(recursive:true);}
}
