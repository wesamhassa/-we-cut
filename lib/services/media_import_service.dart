import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class MediaImportService {
  static const String workspaceRootName = 'WE_CUT';

  static Future<Directory> getWorkspaceDirectory(String subFolder) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, workspaceRootName, subFolder));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<bool> isInsideAppWorkspace(String filePath) async {
    if (filePath.trim().isEmpty) return false;
    final docs = await getApplicationDocumentsDirectory();
    final workspaceRoot = p.normalize(p.join(docs.path, workspaceRootName));
    final normalizedTarget = p.normalize(filePath);
    return p.isWithin(workspaceRoot, normalizedTarget);
  }

  static Future<File> importPickedFile({
    required PlatformFile pickedFile,
    required String subFolder,
    required String prefix,
    required String fallbackExtension,
  }) async {
    final workspace = await getWorkspaceDirectory(subFolder);
    final rawExt = p.extension(pickedFile.name).toLowerCase();
    final cleanExt = rawExt.isEmpty
        ? (fallbackExtension.startsWith('.')
            ? fallbackExtension
            : '.$fallbackExtension')
        : rawExt;

    final safeFileName =
        '${prefix}_${DateTime.now().microsecondsSinceEpoch}$cleanExt';
    final destination = File(p.join(workspace.path, safeFileName));

    try {
      if (pickedFile.path != null && pickedFile.path!.isNotEmpty) {
        final source = File(pickedFile.path!);
        if (await source.exists() && await source.length() > 0) {
          await source.copy(destination.path);
          return await _verifyDestination(destination);
        }
      }

      final Uint8List? bytes = pickedFile.bytes;
      if (bytes != null && bytes.isNotEmpty) {
        await destination.writeAsBytes(bytes, flush: true);
        return await _verifyDestination(destination);
      }

      final Stream<List<int>>? stream = pickedFile.readStream;
      if (stream != null) {
        final sink = destination.openWrite();
        try {
          await for (final chunk in stream) {
            sink.add(chunk);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        return await _verifyDestination(destination);
      }

      throw Exception(
        'لم يوفر النظام مسار الملف أو بياناته أو تدفق القراءة.',
      );
    } catch (e) {
      if (await destination.exists()) {
        await destination.delete();
      }
      rethrow;
    }
  }

  static Future<File> _verifyDestination(File file) async {
    if (!await file.exists() || await file.length() == 0) {
      throw Exception('فشل نسخ الملف المستورد أو أن الملف الناتج فارغ.');
    }
    return file;
  }

  static Future<void> deleteFileSafely(String filePath) async {
    try {
      if (filePath.trim().isEmpty) return;
      final file = File(filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
