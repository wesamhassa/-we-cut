/// Maps a two-track cut to a common playback clock, without changing media.
class TimelineClip {
  const TimelineClip(this.startMs, this.endMs);
  final int startMs, endMs;
  int get durationMs => endMs - startMs;

  static TimelineClip validated(int sourceMs, int? start, int? end) {
    if (sourceMs < 200) throw const FormatException('Source too short');
    if (start == null || end == null || start < 0 || end > sourceMs ||
        end - start < 200) return TimelineClip(0, sourceMs);
    return TimelineClip(start, end);
  }

  @override
  bool operator ==(Object other) =>
      other is TimelineClip && startMs == other.startMs && endMs == other.endMs;
  @override
  int get hashCode => Object.hash(startMs, endMs);
}

class TimelinePreviewPlan {
  const TimelinePreviewPlan({
    required this.video, required this.audio, required this.audioGain,
    required this.keepOriginal, required this.originalGain,
  });
  final TimelineClip video, audio;
  final double audioGain, originalGain;
  final bool keepOriginal;

  int get durationMs => video.durationMs < audio.durationMs ? video.durationMs : audio.durationMs;
  int clamp(int ms) => ms.clamp(0, durationMs).toInt();
  int videoAt(int projectMs) => video.startMs + clamp(projectMs);
  int audioAt(int projectMs) => audio.startMs + clamp(projectMs);
  int projectAtVideo(int sourceMs) => clamp(sourceMs - video.startMs);
  bool correctAudio(int projectMs, int observedAudioMs) =>
      (audioAt(projectMs) - observedAudioMs).abs() > 250;

  /// FFmpeg amix divides the two active inputs by two in the final mix.
  /// Native media players cannot guarantee sample-accurate mixing or >1 gain.
  (double, double) previewGains({required bool hasOriginalAudio, bool originalOnly = false}) {
    if (originalOnly) return (hasOriginalAudio ? 1.0 : 0.0, 0.0);
    final mix = keepOriginal && hasOriginalAudio;
    return (mix ? (originalGain / 2).clamp(0.0, 1.0).toDouble() : 0.0,
      (audioGain / (mix ? 2 : 1)).clamp(0.0, 1.0).toDouble());
  }

  TimelinePreviewPlan copyWith({
    TimelineClip? video, TimelineClip? audio, double? audioGain,
    bool? keepOriginal, double? originalGain,
  }) => TimelinePreviewPlan(video: video ?? this.video, audio: audio ?? this.audio,
      audioGain: audioGain ?? this.audioGain, keepOriginal: keepOriginal ?? this.keepOriginal,
      originalGain: originalGain ?? this.originalGain);

  @override
  bool operator ==(Object other) => other is TimelinePreviewPlan &&
      video == other.video && audio == other.audio && audioGain == other.audioGain &&
      originalGain == other.originalGain && keepOriginal == other.keepOriginal;
  @override
  int get hashCode => Object.hash(video, audio, audioGain, keepOriginal, originalGain);
}
