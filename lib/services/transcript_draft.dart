import 'dart:convert';
import 'dart:io';
import 'transcription_service.dart';

class TranscriptDraft {
  const TranscriptDraft({required this.text, required this.format, required this.edited, this.result});
  final String text, format;
  final bool edited;
  final TranscriptionResult? result;
  static const maxBytes = 8 * 1024 * 1024;
  Map<String,dynamic> toJson() => {
    'version':1, 'text':text, 'format':format, 'edited':edited,
    if(result != null) 'result': {
      'text':result!.text,
      'segments':result!.segments.map((s)=>{'start':s.startMs/1000,'end':s.endMs/1000,'text':s.text}).toList(),
    },
  };
  factory TranscriptDraft.fromJson(dynamic data) {
    if(data is! Map || data['version'] != 1 || data['text'] is! String ||
      !['txt','srt','vtt'].contains(data['format']) || data['edited'] is! bool) {
      throw const FormatException('Invalid draft');
    }
    return TranscriptDraft(text:data['text'] as String, format:data['format'] as String,
      edited:data['edited'] as bool, result:data['result']==null?null:TranscriptionResult.fromJson(data['result']));
  }
  static Future<TranscriptDraft?> load(File file) async {
    if(!await file.exists()) return null;
    if(await file.length()>maxBytes) throw const FormatException('Draft too large');
    return TranscriptDraft.fromJson(jsonDecode(await file.readAsString()));
  }
  Future<void> save(File file) async {
    final bytes=utf8.encode(jsonEncode(toJson()));
    if(bytes.length>maxBytes) throw const FormatException('Draft too large');
    await file.parent.create(recursive:true);
    final temp=File(file.path+'.tmp');
    try {
      await temp.writeAsBytes(bytes,flush:true);
      await temp.rename(file.path);
    } finally {
      if(await temp.exists()) await temp.delete();
    }
  }
}
