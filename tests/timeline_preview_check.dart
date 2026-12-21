import '../lib/services/timeline_preview_plan.dart';

void expect(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void main() {
  const plan = TimelinePreviewPlan(video: TimelineClip(1000, 9000),
    audio: TimelineClip(3000, 8000), audioGain: 1.5,
    keepOriginal: true, originalGain: 0.4);
  expect(plan.durationMs == 5000, 'Preview must end at shorter selected track');
  expect(plan.videoAt(2000) == 3000 && plan.audioAt(2000) == 5000, 'Independent trim offsets');
  expect(plan.videoAt(99999) == 6000 && plan.audioAt(99999) == 8000, 'Bounded end seek');
  expect(plan.videoAt(-42) == 1000 && plan.projectAtVideo(500) == 0, 'Clamp seek before trim');
  expect(plan.projectAtVideo(4000) == 3000, 'Master clock mapping');
  expect(!plan.correctAudio(1000, 4200) && plan.correctAudio(1000, 4300), 'Drift threshold');
  expect(plan.previewGains(hasOriginalAudio: true) == (0.2, 0.75), 'Two input mix');
  expect(plan.previewGains(hasOriginalAudio: false) == (0.0, 1.0), 'Missing original audio');
  expect(plan.previewGains(hasOriginalAudio: true, originalOnly: true) == (1.0, 0.0), 'Original comparison');
  expect(TimelineClip.validated(6000, 7000, 8000) == const TimelineClip(0, 6000), 'Invalid restoration');
  expect(TimelineClip.validated(6000, 1000, 1100) == const TimelineClip(0, 6000), 'Too-short selection restoration');
  expect(plan.copyWith(audioGain: 1.0) != plan, 'Undo snapshot comparison');
  expect(plan.copyWith() == plan, 'Identical snapshot comparison');
  expect(plan.copyWith(audio: const TimelineClip(0, 10000)).durationMs == 8000, 'Video-shorter case');
  print('Timeline mapping, gain, drift and range checks passed.');
}
