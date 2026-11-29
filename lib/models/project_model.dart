import 'dart:convert';
import 'dart:math' as math;

enum ProjectAspectRatio {
  vertical9x16,
  horizontal16x9,
  square1x1,
}

extension ProjectAspectRatioExt on ProjectAspectRatio {
  String get label {
    switch (this) {
      case ProjectAspectRatio.vertical9x16:
        return '9:16 (ريلز)';
      case ProjectAspectRatio.horizontal16x9:
        return '16:9 (أفقي)';
      case ProjectAspectRatio.square1x1:
        return '1:1 (مربع)';
    }
  }

  int get width {
    switch (this) {
      case ProjectAspectRatio.vertical9x16:
        return 1080;
      case ProjectAspectRatio.horizontal16x9:
        return 1920;
      case ProjectAspectRatio.square1x1:
        return 1080;
    }
  }

  int get height {
    switch (this) {
      case ProjectAspectRatio.vertical9x16:
        return 1920;
      case ProjectAspectRatio.horizontal16x9:
        return 1080;
      case ProjectAspectRatio.square1x1:
        return 1080;
    }
  }

  double get ratioValue => width / height;
}

enum AudioSyncMode {
  cutAtShortest,
  extendLastFrame,
  loopVideoToAudio,
}

extension AudioSyncModeExt on AudioSyncMode {
  String get label {
    switch (this) {
      case AudioSyncMode.cutAtShortest:
        return 'إنهاء عند أقصر مسار';
      case AudioSyncMode.extendLastFrame:
        return 'تمديد آخر مشهد حتى نهاية التلاوة';
      case AudioSyncMode.loopVideoToAudio:
        return 'تكرار الفيديو حتى نهاية التلاوة';
    }
  }
}

enum TextVerticalAlignment {
  top,
  center,
  bottom,
}

class TimelineBounds {
  static const int minSegmentMs = 200;
  static const int maxOffsetMs = 3600000;

  static ({int durationMs, int trimStartMs, int trimEndMs}) normalizeTrim({
    required int durationMs,
    required int trimStartMs,
    required int trimEndMs,
  }) {
    final safeDuration = math.max(minSegmentMs, durationMs).toInt();
    final maxStart = math.max(0, safeDuration - minSegmentMs).toInt();
    final safeStart = trimStartMs.clamp(0, maxStart).toInt();
    final safeEnd = trimEndMs.clamp(safeStart + minSegmentMs, safeDuration).toInt();

    return (
      durationMs: safeDuration,
      trimStartMs: safeStart,
      trimEndMs: safeEnd,
    );
  }

  static int parseInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  static double parseDouble(dynamic value, {double fallback = 0.0}) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? fallback;
    return fallback;
  }

  static bool parseBool(dynamic value, {bool fallback = false}) {
    if (value is bool) return value;
    if (value is String) {
      if (value.toLowerCase() == 'true') return true;
      if (value.toLowerCase() == 'false') return false;
    }
    return fallback;
  }
}

class VideoClipItem {
  final String id;
  final String path;
  final String name;
  final int durationMs;
  final int trimStartMs;
  final int trimEndMs;

  VideoClipItem({
    required this.id,
    required this.path,
    required this.name,
    required int durationMs,
    required int trimStartMs,
    required int trimEndMs,
  })  : durationMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).durationMs,
        trimStartMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).trimStartMs,
        trimEndMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).trimEndMs;

  int get effectiveDurationMs =>
      (trimEndMs - trimStartMs).clamp(TimelineBounds.minSegmentMs, durationMs).toInt();

  VideoClipItem copyWith({
    String? id,
    String? path,
    String? name,
    int? durationMs,
    int? trimStartMs,
    int? trimEndMs,
  }) {
    return VideoClipItem(
      id: id ?? this.id,
      path: path ?? this.path,
      name: name ?? this.name,
      durationMs: durationMs ?? this.durationMs,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'path': path,
        'name': name,
        'durationMs': durationMs,
        'trimStartMs': trimStartMs,
        'trimEndMs': trimEndMs,
      };

  factory VideoClipItem.fromMap(Map<String, dynamic> map) {
    final rawDuration =
        TimelineBounds.parseInt(map['durationMs'], fallback: 5000);
    final rawStart = TimelineBounds.parseInt(map['trimStartMs'], fallback: 0);
    final rawEnd =
        TimelineBounds.parseInt(map['trimEndMs'], fallback: rawDuration);

    return VideoClipItem(
      id: (map['id'] as String?)?.trim().isNotEmpty == true
          ? map['id'] as String
          : 'vclip_${DateTime.now().microsecondsSinceEpoch}',
      path: map['path'] as String? ?? '',
      name: map['name'] as String? ?? 'مقطع فيديو',
      durationMs: rawDuration,
      trimStartMs: rawStart,
      trimEndMs: rawEnd,
    );
  }
}

class AudioTrackItem {
  final String id;
  final String path;
  final String name;
  final int durationMs;
  final int startOffsetMs;
  final int trimStartMs;
  final int trimEndMs;
  final double volume;

  AudioTrackItem({
    required this.id,
    required this.path,
    required this.name,
    required int durationMs,
    int startOffsetMs = 0,
    required int trimStartMs,
    required int trimEndMs,
    double volume = 1.0,
  })  : durationMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).durationMs,
        trimStartMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).trimStartMs,
        trimEndMs = TimelineBounds.normalizeTrim(
          durationMs: durationMs,
          trimStartMs: trimStartMs,
          trimEndMs: trimEndMs,
        ).trimEndMs,
        startOffsetMs = startOffsetMs.clamp(0, TimelineBounds.maxOffsetMs).toInt(),
        volume = volume.isFinite ? volume.clamp(0.0, 2.5).toDouble() : 1.0;

  int get effectiveDurationMs =>
      (trimEndMs - trimStartMs).clamp(TimelineBounds.minSegmentMs, durationMs).toInt();

  int get timelineEndMs => startOffsetMs + effectiveDurationMs;

  AudioTrackItem copyWith({
    String? id,
    String? path,
    String? name,
    int? durationMs,
    int? startOffsetMs,
    int? trimStartMs,
    int? trimEndMs,
    double? volume,
  }) {
    return AudioTrackItem(
      id: id ?? this.id,
      path: path ?? this.path,
      name: name ?? this.name,
      durationMs: durationMs ?? this.durationMs,
      startOffsetMs: startOffsetMs ?? this.startOffsetMs,
      trimStartMs: trimStartMs ?? this.trimStartMs,
      trimEndMs: trimEndMs ?? this.trimEndMs,
      volume: volume ?? this.volume,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'path': path,
        'name': name,
        'durationMs': durationMs,
        'startOffsetMs': startOffsetMs,
        'trimStartMs': trimStartMs,
        'trimEndMs': trimEndMs,
        'volume': volume,
      };

  factory AudioTrackItem.fromMap(Map<String, dynamic> map) {
    final rawDuration =
        TimelineBounds.parseInt(map['durationMs'], fallback: 5000);
    final rawStart = TimelineBounds.parseInt(map['trimStartMs'], fallback: 0);
    final rawEnd =
        TimelineBounds.parseInt(map['trimEndMs'], fallback: rawDuration);

    return AudioTrackItem(
      id: (map['id'] as String?)?.trim().isNotEmpty == true
          ? map['id'] as String
          : 'atrack_${DateTime.now().microsecondsSinceEpoch}',
      path: map['path'] as String? ?? '',
      name: map['name'] as String? ?? 'مسار صوتي',
      durationMs: rawDuration,
      startOffsetMs: TimelineBounds.parseInt(map['startOffsetMs'], fallback: 0),
      trimStartMs: rawStart,
      trimEndMs: rawEnd,
      volume: TimelineBounds.parseDouble(map['volume'], fallback: 1.0),
    );
  }
}

class TextOverlayItem {
  final String id;
  final String text;
  final int startMs;
  final int endMs;
  final double fontSize;
  final int colorValue;
  final TextVerticalAlignment alignment;
  final bool showBackdrop;

  TextOverlayItem({
    required this.id,
    required this.text,
    required int startMs,
    required int endMs,
    double fontSize = 44.0,
    this.colorValue = 0xFFFFFFFF,
    this.alignment = TextVerticalAlignment.bottom,
    this.showBackdrop = true,
  })  : startMs = math.max(0, startMs).toInt(),
        endMs = math.max(
          math.max(0, startMs) + TimelineBounds.minSegmentMs,
          endMs,
        ).toInt(),
        fontSize = fontSize.isFinite ? fontSize.clamp(16.0, 120.0).toDouble() : 44.0;

  int get durationMs => endMs - startMs;

  TextOverlayItem copyWith({
    String? id,
    String? text,
    int? startMs,
    int? endMs,
    double? fontSize,
    int? colorValue,
    TextVerticalAlignment? alignment,
    bool? showBackdrop,
  }) {
    return TextOverlayItem(
      id: id ?? this.id,
      text: text ?? this.text,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      fontSize: fontSize ?? this.fontSize,
      colorValue: colorValue ?? this.colorValue,
      alignment: alignment ?? this.alignment,
      showBackdrop: showBackdrop ?? this.showBackdrop,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'text': text,
        'startMs': startMs,
        'endMs': endMs,
        'fontSize': fontSize,
        'colorValue': colorValue,
        'alignment': alignment.name,
        'showBackdrop': showBackdrop,
      };

  factory TextOverlayItem.fromMap(Map<String, dynamic> map) {
    final alignName = map['alignment'] as String? ?? 'bottom';
    final align = TextVerticalAlignment.values.firstWhere(
      (e) => e.name == alignName,
      orElse: () => TextVerticalAlignment.bottom,
    );

    final start = TimelineBounds.parseInt(map['startMs'], fallback: 0);
    final end = TimelineBounds.parseInt(map['endMs'], fallback: start + 5000);

    return TextOverlayItem(
      id: (map['id'] as String?)?.trim().isNotEmpty == true
          ? map['id'] as String
          : 'txt_${DateTime.now().microsecondsSinceEpoch}',
      text: map['text'] as String? ?? '',
      startMs: start,
      endMs: end,
      fontSize: TimelineBounds.parseDouble(map['fontSize'], fallback: 44.0),
      colorValue: TimelineBounds.parseInt(map['colorValue'], fallback: 0xFFFFFFFF),
      alignment: align,
      showBackdrop: TimelineBounds.parseBool(map['showBackdrop'], fallback: true),
    );
  }
}

class WeCutProject {
  static const int schemaVersion = 2;

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final ProjectAspectRatio aspectRatio;
  final AudioSyncMode audioSyncMode;
  final bool keepOriginalVideoAudio;
  final double originalVideoVolume;
  final List<VideoClipItem> videoClips;
  final AudioTrackItem? audioTrack;
  final List<TextOverlayItem> textOverlays;
  final String? lastExportedPath;

  const WeCutProject({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.aspectRatio = ProjectAspectRatio.vertical9x16,
    this.audioSyncMode = AudioSyncMode.cutAtShortest,
    this.keepOriginalVideoAudio = false,
    this.originalVideoVolume = 0.25,
    this.videoClips = const [],
    this.audioTrack,
    this.textOverlays = const [],
    this.lastExportedPath,
  });

  int get totalVideoDurationMs => videoClips.fold<int>(
        0,
        (sum, clip) => sum + clip.effectiveDurationMs,
      );

  int get totalAudioSpanMs =>
      audioTrack == null ? 0 : audioTrack!.timelineEndMs;

  int get totalTimelineDurationMs {
    final vDur = totalVideoDurationMs;
    final aSpan = totalAudioSpanMs;

    if (vDur <= 0) return aSpan;
    if (aSpan <= 0 || audioTrack == null) return vDur;

    switch (audioSyncMode) {
      case AudioSyncMode.cutAtShortest:
        if (audioTrack!.startOffsetMs >= vDur) return vDur;
        return math.min(vDur, aSpan).toInt();
      case AudioSyncMode.extendLastFrame:
      case AudioSyncMode.loopVideoToAudio:
        return math.max(vDur, aSpan).toInt();
    }
  }

  Set<String> get referencedFilePaths {
    final paths = <String>{};
    for (final clip in videoClips) {
      if (clip.path.isNotEmpty) paths.add(clip.path);
    }
    if (audioTrack != null && audioTrack!.path.isNotEmpty) {
      paths.add(audioTrack!.path);
    }
    if (lastExportedPath != null && lastExportedPath!.isNotEmpty) {
      paths.add(lastExportedPath!);
    }
    return paths;
  }

  WeCutProject copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    DateTime? updatedAt,
    ProjectAspectRatio? aspectRatio,
    AudioSyncMode? audioSyncMode,
    bool? keepOriginalVideoAudio,
    double? originalVideoVolume,
    List<VideoClipItem>? videoClips,
    AudioTrackItem? audioTrack,
    bool clearAudioTrack = false,
    List<TextOverlayItem>? textOverlays,
    String? lastExportedPath,
    bool clearLastExportedPath = false,
  }) {
    return WeCutProject(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      aspectRatio: aspectRatio ?? this.aspectRatio,
      audioSyncMode: audioSyncMode ?? this.audioSyncMode,
      keepOriginalVideoAudio:
          keepOriginalVideoAudio ?? this.keepOriginalVideoAudio,
      originalVideoVolume: originalVideoVolume != null
          ? originalVideoVolume.clamp(0.0, 2.0).toDouble()
          : this.originalVideoVolume,
      videoClips: videoClips ?? this.videoClips,
      audioTrack: clearAudioTrack ? null : (audioTrack ?? this.audioTrack),
      textOverlays: textOverlays ?? this.textOverlays,
      lastExportedPath: clearLastExportedPath
          ? null
          : (lastExportedPath ?? this.lastExportedPath),
    );
  }

  Map<String, dynamic> toMap() => {
        'schemaVersion': schemaVersion,
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'aspectRatio': aspectRatio.name,
        'audioSyncMode': audioSyncMode.name,
        'keepOriginalVideoAudio': keepOriginalVideoAudio,
        'originalVideoVolume': originalVideoVolume,
        'videoClips': videoClips.map((e) => e.toMap()).toList(),
        'audioTrack': audioTrack?.toMap(),
        'textOverlays': textOverlays.map((e) => e.toMap()).toList(),
        'lastExportedPath': lastExportedPath,
      };

  factory WeCutProject.fromMap(Map<String, dynamic> map) {
    final ratioName = map['aspectRatio'] as String? ?? 'vertical9x16';
    final ratio = ProjectAspectRatio.values.firstWhere(
      (e) => e.name == ratioName,
      orElse: () => ProjectAspectRatio.vertical9x16,
    );

    final syncName = map['audioSyncMode'] as String? ?? 'cutAtShortest';
    final sync = AudioSyncMode.values.firstWhere(
      (e) => e.name == syncName,
      orElse: () => AudioSyncMode.cutAtShortest,
    );

    final clips = <VideoClipItem>[];
    final clipsRaw = map['videoClips'];
    if (clipsRaw is List) {
      for (final item in clipsRaw) {
        if (item is Map) {
          final parsed =
              VideoClipItem.fromMap(Map<String, dynamic>.from(item));
          if (parsed.path.isNotEmpty) {
            clips.add(parsed);
          }
        }
      }
    }

    final texts = <TextOverlayItem>[];
    final textsRaw = map['textOverlays'];
    if (textsRaw is List) {
      for (final item in textsRaw) {
        if (item is Map) {
          texts.add(TextOverlayItem.fromMap(Map<String, dynamic>.from(item)));
        }
      }
    }

    AudioTrackItem? parsedAudio;
    final audioRaw = map['audioTrack'];
    if (audioRaw is Map) {
      final candidate =
          AudioTrackItem.fromMap(Map<String, dynamic>.from(audioRaw));
      if (candidate.path.isNotEmpty) {
        parsedAudio = candidate;
      }
    }

    final rawId = (map['id'] as String?)?.trim();
    final safeId = (rawId != null && rawId.isNotEmpty)
        ? rawId
        : 'proj_${DateTime.now().microsecondsSinceEpoch}';

    final rawTitle = (map['title'] as String?)?.trim();
    final safeTitle = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : 'مشروع بدون عنوان';

    return WeCutProject(
      id: safeId,
      title: safeTitle,
      createdAt: DateTime.tryParse(map['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      aspectRatio: ratio,
      audioSyncMode: sync,
      keepOriginalVideoAudio:
          TimelineBounds.parseBool(map['keepOriginalVideoAudio']),
      originalVideoVolume: TimelineBounds.parseDouble(
        map['originalVideoVolume'],
        fallback: 0.25,
      ).clamp(0.0, 2.0).toDouble(),
      videoClips: clips,
      audioTrack: parsedAudio,
      textOverlays: texts,
      lastExportedPath: map['lastExportedPath'] as String?,
    );
  }

  String toJson() => jsonEncode(toMap());

  factory WeCutProject.fromJson(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map) {
      throw const FormatException('بنية JSON للمشروع غير صالحة.');
    }
    return WeCutProject.fromMap(Map<String, dynamic>.from(decoded));
  }

  static WeCutProject? tryFromJson(String source) {
    try {
      if (source.trim().isEmpty) return null;
      return WeCutProject.fromJson(source);
    } catch (_) {
      return null;
    }
  }
}