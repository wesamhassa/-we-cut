import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// Local-only snapshots. Media are referenced, never copied or deleted here.
class MergeProject {
  const MergeProject({
    required this.name,
    required this.updatedAt,
    required this.data,
  });

  final String name;
  final DateTime updatedAt;
  final Map<String, dynamic> data;

  Map<String, dynamic> toJson() => {
    'version': 1, 'name': name,
    'updatedAt': updatedAt.toUtc().toIso8601String(), 'data': data,
  };

  factory MergeProject.fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['version'] != 1 ||
        json['name'] is! String || json['updatedAt'] is! String ||
        json['data'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid project format');
    }
    final data = json['data'] as Map<String, dynamic>;
    final videos = data['videos'];
    if (videos is! List || videos.any((v) => v is! String || v.isEmpty)) {
      throw const FormatException('Invalid videos');
    }
    for (final key in ['baseVideo', 'audioTrack']) {
      final path = data[key];
      if (path != null && (path is! String || path.isEmpty)) {
        throw FormatException('Invalid $key');
      }
    }
    for (final key in ['baseName', 'audioName', 'text']) {
      if (data[key] is! String) throw FormatException('Invalid $key');
    }
    for (final key in ['videoRange', 'audioRange']) {
      final range = data[key];
      if (range != null && (range is! List || range.length != 2 ||
          range.any((v) => v is! num || !v.isFinite) ||
          (range[0] as num) < 0 || (range[1] as num) <= (range[0] as num))) {
        throw FormatException('Invalid $key');
      }
    }
    for (final key in ['audioVolume', 'originalVolume']) {
      final v = data[key];
      final max = key == 'audioVolume' ? 2 : 1;
      if (v is! num || !v.isFinite || v < 0 || v > max) {
        throw FormatException('Invalid $key');
      }
    }
    if (data['keepOriginal'] is! bool) {
      throw const FormatException('Invalid original audio setting');
    }
    return MergeProject(name: json['name'] as String,
      updatedAt: DateTime.parse(json['updatedAt'] as String), data: data);
  }
}

class MergeProjectListing {
  const MergeProjectListing(this.projects, this.unreadable);
  final List<MergeProject> projects;
  final int unreadable;
}

class MergeProjectStore {
  MergeProjectStore(this.directory);
  final Directory directory;
  static Future<void> _pending = Future<void>.value();

  File get _draft => File(p.join(directory.path, 'draft.json'));

  Future<MergeProject?> loadDraft() async {
    await _pending;
    if (!await _draft.exists()) return null;
    return _read(_draft);
  }

  Future<void> saveDraft(MergeProject project) => _write(_draft, project);

  Future<void> saveCopy(MergeProject project) {
    final random = Random.secure().nextInt(1 << 32);
    final id = 'project_${DateTime.now().microsecondsSinceEpoch}_$random.json';
    return _write(File(p.join(directory.path, id)), project);
  }

  Future<MergeProjectListing> list() async {
    await _pending;
    if (!await directory.exists()) return const MergeProjectListing([], 0);
    final projects = <MergeProject>[];
    var unreadable = 0;
    await for (final entry in directory.list(followLinks: false)) {
      final name = p.basename(entry.path);
      if (entry is! File || !name.startsWith('project_') || !name.endsWith('.json')) continue;
      try { projects.add(await _read(entry)); } catch (_) { unreadable++; }
    }
    projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return MergeProjectListing(projects, unreadable);
  }

  Future<MergeProject> _read(File file) async =>
      MergeProject.fromJson(jsonDecode(await file.readAsString()));

  Future<void> _write(File file, MergeProject project) {
    // Capture and validate now, not after another editor mutation.
    final payload = jsonEncode(project.toJson());
    MergeProject.fromJson(jsonDecode(payload));
    final write = _pending.then((_) async {
      await directory.create(recursive: true);
      final temp = File('${file.path}.tmp');
      try {
        await temp.writeAsString(payload, flush: true);
        // Atomic replacement on Android/Linux; never delete the old file first.
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
    _pending = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
  }
}
