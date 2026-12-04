import 'dart:convert';
import 'dart:io';
import 'transcript_draft.dart';

class SavedTranscript {
  const SavedTranscript(this.file, this.name, this.draft, {this.audioPath});
  final File file;
  final String name;
  final TranscriptDraft draft;
  final String? audioPath;
}

class TranscriptLibrary {
  const TranscriptLibrary(this.directory);
  final Directory directory;
  static const maxAudioBytes = 100 * 1024 * 1024;
  static const maxProjectBytes = TranscriptDraft.maxBytes + 4096;
  String _name(String value) {
    final name = value.trim();
    if (name.isEmpty || name.length > 120) throw const FormatException('Invalid name');
    return name;
  }
  Future<SavedTranscript> _read(File file) async {
    if (await file.length() > maxProjectBytes) throw const FormatException('Project too large');
    final data = jsonDecode(await file.readAsString());
    if (data is! Map || data['name'] is! String) throw const FormatException('Invalid project');
    final audio = data['audio'];
    String? audioPath;
    if (audio is String && RegExp(r'^[0-9]+[.][a-z0-9]{1,5}$').hasMatch(audio) &&
        file.path.endsWith('.json') && audio.split('.').first == file.uri.pathSegments.last.split('.').first) {
      final candidate = File(directory.path + '/' + audio);
      if (await candidate.exists()) audioPath = candidate.path;
    }
    return SavedTranscript(file, _name(data['name'] as String), TranscriptDraft.fromJson(data['draft']), audioPath:audioPath);
  }
  Future<List<SavedTranscript>> list() async {
    if (!await directory.exists()) return [];
    final items = <SavedTranscript>[];
    await for (final entry in directory.list(followLinks:false)) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try { items.add(await _read(entry)); } catch (_) { continue; }
    }
    items.sort((a,b)=>b.file.path.compareTo(a.file.path));
    return items;
  }
  Future<void> _write(File file, String name, TranscriptDraft draft, String? audio) async {
    final bytes = utf8.encode(jsonEncode({'name':_name(name),'draft':draft.toJson(),if(audio!=null)'audio':audio}));
    if (bytes.length > maxProjectBytes) throw const FormatException('Project too large');
    final temp = File(file.path + '.tmp');
    try {
      await temp.writeAsBytes(bytes,flush:true);
      await temp.rename(file.path);
    } finally { if (await temp.exists()) await temp.delete(); }
  }
  Future<void> save(String name, TranscriptDraft draft, {String? audioPath}) async {
    name = _name(name);
    await directory.create(recursive:true);
    var id = DateTime.now().microsecondsSinceEpoch;
    while (await File(directory.path + '/' + id.toString() + '.json').exists()) { id++; }
    final file = File(directory.path + '/' + id.toString() + '.json');
    File? copy;
    try {
      if (audioPath != null) {
        final source = File(audioPath);
        final length = await source.length();
        if (length <= 0 || length > maxAudioBytes) throw const FormatException('Invalid audio size');
        final ext = source.path.split('.').last.toLowerCase();
        if (!['mp3','wav','m4a','aac','ogg','flac','mp4','webm','opus'].contains(ext)) throw const FormatException('Unsupported recording');
        copy = File(directory.path + '/' + id.toString() + '.' + ext);
        await source.copy(copy.path);
        if (await copy.length() != length) throw const FormatException('Incomplete audio copy');
      }
      await _write(file,name,draft,copy?.uri.pathSegments.last);
    } catch (_) {
      if (copy != null && await copy.exists()) await copy.delete();
      rethrow;
    }
  }
  Future<void> rename(SavedTranscript item, String name) async {
    final current = await _read(item.file);
    await _write(current.file,name,current.draft,current.audioPath == null ? null : File(current.audioPath!).uri.pathSegments.last);
  }
  Future<void> remove(SavedTranscript item) async {
    final current = await _read(item.file);
    await current.file.delete();
    if (current.audioPath != null) {
      final audio = File(current.audioPath!);
      if (await audio.exists()) await audio.delete();
    }
  }
  Future<File> backup(SavedTranscript item, Directory target) async {
    await target.create(recursive:true);
    final file = File(target.path + '/wecut-' + DateTime.now().microsecondsSinceEpoch.toString() + '.wecut.json');
    // Portable text/timing backup, intentionally excludes potentially large media.
    await _write(file,item.name,item.draft,null);
    return file;
  }
  Future<void> restore(File file) async {
    if (await file.length() > maxProjectBytes) throw const FormatException('Backup too large');
    final data = jsonDecode(await file.readAsString());
    if (data is! Map || data['name'] is! String) throw const FormatException('Invalid backup');
    await save(data['name'] as String,TranscriptDraft.fromJson(data['draft']));
  }
}
