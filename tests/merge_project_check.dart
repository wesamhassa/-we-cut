import 'dart:io';
import '../lib/services/merge_project_store.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

MergeProject project(String name, String text) => MergeProject(
  name: name, updatedAt: DateTime.now(), data: {
    'videos': ['/video/first.mp4', '/video/second.mp4'],
    'baseVideo': '/video/base.mp4', 'audioTrack': '/audio/track.wav',
    'baseName': 'base', 'audioName': 'track', 'text': text,
    'videoRange': [1234, 5678], 'audioRange': null,
    'audioVolume': 1.5, 'originalVolume': 0.25, 'keepOriginal': true,
  },
);

Future<void> main() async {
  final dir = await Directory.systemTemp.createTemp('merge_project');
  try {
    final store = MergeProjectStore(dir);
    check(await store.loadDraft() == null, 'Unexpected draft');
    await store.saveDraft(project('مسودة', 'نص عربي'));
    final restored = (await store.loadDraft())!;
    check(restored.data['text'] == 'نص عربي', 'Arabic text lost');
    check((restored.data['videos'] as List)[1] == '/video/second.mp4', 'Order lost');
    check((restored.data['videoRange'] as List)[0] == 1234, 'Range lost');
    check(restored.data['audioVolume'] == 1.5 && restored.data['keepOriginal'] == true, 'Mix lost');
    await Future.wait([
      store.saveDraft(project('مسودة', 'أول')),
      store.saveDraft(project('مسودة', 'آخر')),
    ]);
    check((await store.loadDraft())!.data['text'] == 'آخر', 'Queued writes out of order');
    await store.saveCopy(project('خطبة أولى', 'الأولى'));
    await store.saveCopy(project('خطبة ثانية', 'الثانية'));
    await File('${dir.path}/project_bad.json').writeAsString('corrupt');
    final list = await store.list();
    check(list.projects.length == 2 && list.unreadable == 1, 'Project list invalid');
    check(list.projects.any((x) => x.name == 'خطبة أولى' && x.data['text'] == 'الأولى'), 'Named snapshot lost');
    check((await store.loadDraft())!.data['text'] == 'آخر', 'Copy overwrote draft');
    check(!await File('${dir.path}/draft.json.tmp').exists(), 'Temporary file leaked');
    var rejected = false;
    try {
      final bad = project('bad', 'bad');
      bad.data['videoRange'] = [5, 2];
      await store.saveDraft(bad);
    } on FormatException { rejected = true; }
    check(rejected, 'Invalid range accepted');
    check((await store.loadDraft())!.data['text'] == 'آخر', 'Invalid write damaged draft');
    print('Merge project persistence checks passed');
  } finally {
    await dir.delete(recursive: true);
  }
}
