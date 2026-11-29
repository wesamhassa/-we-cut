import 'package:shared_preferences/shared_preferences.dart';

import '../models/project_model.dart';
import 'media_import_service.dart';

class ProjectStorageService {
  static const String _storageKey = 'we_cut_saved_projects_v2';
  static const String _legacyStorageKey = 'we_cut_saved_projects_v1';

  static Future<List<WeCutProject>> loadProjects() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_storageKey) ??
        prefs.getStringList(_legacyStorageKey) ??
        [];

    final loaded = <WeCutProject>[];
    final seenIds = <String>{};

    for (final raw in rawList) {
      final project = WeCutProject.tryFromJson(raw);
      if (project != null && !seenIds.contains(project.id)) {
        seenIds.add(project.id);
        loaded.add(project);
      }
    }

    loaded.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return loaded;
  }

  static Future<void> saveProjects(List<WeCutProject> projects) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = projects.map((p) => p.toJson()).toList();
    await prefs.setStringList(_storageKey, encoded);
  }

  static Future<void> cleanupUnusedFiles({
    required Set<String> candidatePaths,
    required List<WeCutProject> remainingProjects,
  }) async {
    if (candidatePaths.isEmpty) return;

    final stillReferenced = <String>{};
    for (final project in remainingProjects) {
      stillReferenced.addAll(project.referencedFilePaths);
    }

    for (final path in candidatePaths) {
      if (stillReferenced.contains(path)) continue;
      final isInternal = await MediaImportService.isInsideAppWorkspace(path);
      if (isInternal) {
        await MediaImportService.deleteFileSafely(path);
      }
    }
  }
}
