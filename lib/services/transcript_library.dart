import 'dart:convert';
import 'dart:io';
import 'transcript_draft.dart';

class SavedTranscript {
  const SavedTranscript(this.file, this.name, this.draft);
  final File file;
  final String name;
  final TranscriptDraft draft;
}

class TranscriptLibrary {
  const TranscriptLibrary(this.directory);
  final Directory directory;
  Future<List<SavedTranscript>> list() async {
    if (!await directory.exists()) return [];
    final items = <SavedTranscript>[];
    await for (final entry in directory.list(followLinks:false)) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        if (await entry.length() > TranscriptDraft.maxBytes + 4096) continue;
        final data = jsonDecode(await entry.readAsString());
        if (data is! Map || data['name'] is! String) continue;
        items.add(SavedTranscript(entry, data['name'] as String, TranscriptDraft.fromJson(data['draft'])));
      } catch (_) { continue; }
    }
    items.sort((a,b)=>b.file.path.compareTo(a.file.path));
    return items;
  }
  Future<void> save(String name, TranscriptDraft draft) async {
    name = name.trim();
    if (name.isEmpty || name.length > 120) throw const FormatException('Invalid name');
    final bytes = utf8.encode(jsonEncode({'name':name,'draft':draft.toJson()}));
    if (bytes.length > TranscriptDraft.maxBytes + 4096) throw const FormatException('Project too large');
    await directory.create(recursive:true);
    final file = File(directory.path + '/' + DateTime.now().microsecondsSinceEpoch.toString() + '.json');
    final temp = File(file.path + '.tmp');
    try {
      await temp.writeAsBytes(bytes,flush:true);
      await temp.rename(file.path);
    } finally { if (await temp.exists()) await temp.delete(); }
  }
}
