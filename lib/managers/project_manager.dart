import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/project_model.dart';
import '../services/media_import_service.dart';
import '../services/project_storage_service.dart';

class ProjectManager extends ChangeNotifier {
  final List<WeCutProject> _projects = [];
  WeCutProject? _currentProject;
  bool _isInitialized = false;

  Future<void> _saveQueue = Future<void>.value();

  List<WeCutProject> get projects => List.unmodifiable(_projects);
  WeCutProject? get currentProject => _currentProject;
  bool get isInitialized => _isInitialized;

  Future<void> initialize() async {
    if (_isInitialized) return;

    final loaded = await ProjectStorageService.loadProjects();
    _projects
      ..clear()
      ..addAll(loaded);

    if (_projects.isNotEmpty) {
      _currentProject = _projects.first;
    } else {
      final initialProject = _buildDefaultProject();
      _projects.add(initialProject);
      _currentProject = initialProject;
      await _enqueuePersist();
    }

    _isInitialized = true;
    notifyListeners();
  }

  WeCutProject _buildDefaultProject({
    String? title,
    ProjectAspectRatio aspectRatio = ProjectAspectRatio.vertical9x16,
  }) {
    final now = DateTime.now();
    return WeCutProject(
      id: 'proj_${now.microsecondsSinceEpoch}',
      title: (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : 'مشروع إسلامي ${_projects.length + 1}',
      createdAt: now,
      updatedAt: now,
      aspectRatio: aspectRatio,
    );
  }

  WeCutProject get _activeOrCreate {
    if (_currentProject != null) return _currentProject!;
    final created = _buildDefaultProject();
    _currentProject = created;
    _projects.insert(0, created);
    return created;
  }

  Future<void> _enqueuePersist() {
    final snapshot = List<WeCutProject>.from(_projects);
    _saveQueue = _saveQueue.then((_) async {
      await ProjectStorageService.saveProjects(snapshot);
    }).catchError((_) {});
    return _saveQueue;
  }

  Future<void> _commitProjectUpdate(WeCutProject updated) async {
    _currentProject = updated;
    final index = _projects.indexWhere((p) => p.id == updated.id);
    if (index != -1) {
      _projects[index] = updated;
    } else {
      _projects.insert(0, updated);
    }
    _projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    notifyListeners();
    await _enqueuePersist();
  }

  Future<File> importMediaToWorkspace({
    required PlatformFile pickedFile,
    required bool isAudio,
  }) {
    return MediaImportService.importPickedFile(
      pickedFile: pickedFile,
      subFolder: isAudio ? 'audio' : 'video',
      prefix: isAudio ? 'audio' : 'video',
      fallbackExtension: isAudio ? '.mp3' : '.mp4',
    );
  }

  Future<WeCutProject> createNewProject({
    String? title,
    ProjectAspectRatio aspectRatio = ProjectAspectRatio.vertical9x16,
  }) async {
    final project = _buildDefaultProject(
      title: title,
      aspectRatio: aspectRatio,
    );
    _projects.insert(0, project);
    _currentProject = project;
    notifyListeners();
    await _enqueuePersist();
    return project;
  }

  void selectProject(String projectId) {
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) return;
    _currentProject = _projects[index];
    notifyListeners();
  }

  Future<void> deleteProject(String projectId) async {
    final index = _projects.indexWhere((p) => p.id == projectId);
    if (index == -1) return;

    final removedProject = _projects.removeAt(index);

    if (_currentProject?.id == projectId) {
      if (_projects.isNotEmpty) {
        _currentProject = _projects.first;
      } else {
        final fallback = _buildDefaultProject();
        _projects.add(fallback);
        _currentProject = fallback;
      }
    }

    notifyListeners();
    await _enqueuePersist();

    await ProjectStorageService.cleanupUnusedFiles(
      candidatePaths: removedProject.referencedFilePaths,
      remainingProjects: _projects,
    );
  }

  Future<void> addVideoClip({
    required File file,
    required String displayName,
    required Duration duration,
  }) async {
    if (!await file.exists() || await file.length() == 0) {
      throw Exception('ملف الفيديو غير صالح أو غير موجود.');
    }

    final proj = _activeOrCreate;
    final rawDurMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds
        : TimelineBounds.minSegmentMs;

    final clip = VideoClipItem(
      id: 'vclip_${DateTime.now().microsecondsSinceEpoch}',
      path: file.path,
      name: displayName.trim().isNotEmpty ? displayName.trim() : 'مقطع فيديو',
      durationMs: rawDurMs,
      trimStartMs: 0,
      trimEndMs: rawDurMs,
    );

    await _commitProjectUpdate(
      proj.copyWith(
        videoClips: [...proj.videoClips, clip],
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> reorderVideoClips(int oldIndex, int newIndex) async {
    final proj = _activeOrCreate;
    final list = [...proj.videoClips];
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= list.length || oldIndex == newIndex) return;

    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);

    await _commitProjectUpdate(
      proj.copyWith(
        videoClips: list,
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> updateVideoClipTrim(
    String clipId, {
    required int trimStartMs,
    required int trimEndMs,
  }) async {
    final proj = _activeOrCreate;
    bool changed = false;

    final updated = proj.videoClips.map((clip) {
      if (clip.id != clipId) return clip;
      changed = true;
      final normalized = TimelineBounds.normalizeTrim(
        durationMs: clip.durationMs,
        trimStartMs: trimStartMs,
        trimEndMs: trimEndMs,
      );
      return clip.copyWith(
        trimStartMs: normalized.trimStartMs,
        trimEndMs: normalized.trimEndMs,
      );
    }).toList();

    if (!changed) return;

    await _commitProjectUpdate(
      proj.copyWith(
        videoClips: updated,
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> removeVideoClip(String clipId) async {
    final proj = _activeOrCreate;
    final removedClip =
        proj.videoClips.where((c) => c.id == clipId).firstOrNull;
    if (removedClip == null) return;

    final updated = proj.videoClips.where((c) => c.id != clipId).toList();

    await _commitProjectUpdate(
      proj.copyWith(
        videoClips: updated,
        clearLastExportedPath: true,
      ),
    );

    await ProjectStorageService.cleanupUnusedFiles(
      candidatePaths: {removedClip.path},
      remainingProjects: _projects,
    );
  }

  Future<void> setAudioTrack({
    required File file,
    required String displayName,
    required Duration duration,
  }) async {
    if (!await file.exists() || await file.length() == 0) {
      throw Exception('ملف الصوت غير صالح أو غير موجود.');
    }

    final proj = _activeOrCreate;
    final previousAudioPath = proj.audioTrack?.path;
    final rawDurMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds
        : TimelineBounds.minSegmentMs;

    final track = AudioTrackItem(
      id: 'atrack_${DateTime.now().microsecondsSinceEpoch}',
      path: file.path,
      name: displayName.trim().isNotEmpty ? displayName.trim() : 'تلاوة صوتية',
      durationMs: rawDurMs,
      startOffsetMs: 0,
      trimStartMs: 0,
      trimEndMs: rawDurMs,
      volume: 1.0,
    );

    await _commitProjectUpdate(
      proj.copyWith(
        audioTrack: track,
        clearLastExportedPath: true,
      ),
    );

    if (previousAudioPath != null && previousAudioPath != file.path) {
      await ProjectStorageService.cleanupUnusedFiles(
        candidatePaths: {previousAudioPath},
        remainingProjects: _projects,
      );
    }
  }

  Future<void> updateAudioTrack({
    int? startOffsetMs,
    int? trimStartMs,
    int? trimEndMs,
    double? volume,
  }) async {
    final proj = _activeOrCreate;
    final currentAudio = proj.audioTrack;
    if (currentAudio == null) return;

    final normalized = TimelineBounds.normalizeTrim(
      durationMs: currentAudio.durationMs,
      trimStartMs: trimStartMs ?? currentAudio.trimStartMs,
      trimEndMs: trimEndMs ?? currentAudio.trimEndMs,
    );

    final safeOffset = startOffsetMs != null
        ? startOffsetMs.clamp(0, TimelineBounds.maxOffsetMs).toInt()
        : currentAudio.startOffsetMs;

    final safeVolume = (volume != null && volume.isFinite)
        ? volume.clamp(0.0, 2.5).toDouble()
        : currentAudio.volume;

    final updated = currentAudio.copyWith(
      startOffsetMs: safeOffset,
      trimStartMs: normalized.trimStartMs,
      trimEndMs: normalized.trimEndMs,
      volume: safeVolume,
    );

    await _commitProjectUpdate(
      proj.copyWith(
        audioTrack: updated,
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> removeAudioTrack() async {
    final proj = _activeOrCreate;
    final removedPath = proj.audioTrack?.path;
    if (removedPath == null) return;

    await _commitProjectUpdate(
      proj.copyWith(
        clearAudioTrack: true,
        clearLastExportedPath: true,
      ),
    );

    await ProjectStorageService.cleanupUnusedFiles(
      candidatePaths: {removedPath},
      remainingProjects: _projects,
    );
  }

  Future<void> addTextOverlay(TextOverlayItem item) async {
    if (item.text.trim().isEmpty) {
      throw Exception('نص الآية أو الذكر لا يمكن أن يكون فارغاً.');
    }
    final proj = _activeOrCreate;
    await _commitProjectUpdate(
      proj.copyWith(
        textOverlays: [...proj.textOverlays, item],
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> updateTextOverlay(TextOverlayItem item) async {
    final proj = _activeOrCreate;
    final updated = proj.textOverlays
        .map((t) => t.id == item.id ? item : t)
        .toList();
    await _commitProjectUpdate(
      proj.copyWith(
        textOverlays: updated,
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> removeTextOverlay(String id) async {
    final proj = _activeOrCreate;
    final updated = proj.textOverlays.where((t) => t.id != id).toList();
    await _commitProjectUpdate(
      proj.copyWith(
        textOverlays: updated,
        clearLastExportedPath: true,
      ),
    );
  }

  Future<void> updateProjectSettings({
    String? title,
    ProjectAspectRatio? aspectRatio,
    AudioSyncMode? audioSyncMode,
    bool? keepOriginalVideoAudio,
    double? originalVideoVolume,
    String? lastExportedPath,
    bool clearLastExportedPath = false,
  }) async {
    final proj = _activeOrCreate;
    final shouldInvalidateExport = aspectRatio != null ||
        audioSyncMode != null ||
        keepOriginalVideoAudio != null ||
        originalVideoVolume != null;

    await _commitProjectUpdate(
      proj.copyWith(
        title: (title != null && title.trim().isNotEmpty) ? title.trim() : null,
        aspectRatio: aspectRatio,
        audioSyncMode: audioSyncMode,
        keepOriginalVideoAudio: keepOriginalVideoAudio,
        originalVideoVolume: originalVideoVolume,
        lastExportedPath: lastExportedPath,
        clearLastExportedPath: clearLastExportedPath || shouldInvalidateExport,
      ),
    );
  }
}