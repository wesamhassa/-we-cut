import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum _Destination { local, folder, cloud }

class ExportDestinationService {
  ExportDestinationService._();

  static const _channel = MethodChannel('com.wecut/export_destination');
  static const _typeKey = 'export_destination_type';
  static const _folderUriKey = 'export_destination_folder_uri';
  static const _folderNameKey = 'export_destination_folder_name';

  static Future<bool> ensureConfigured(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_typeKey) != null) return true;
    await chooseDestination(context);
    return prefs.getString(_typeKey) != null;
  }

  static Future<void> chooseDestination(BuildContext context) async {
    final selection = await _showDestinationPicker(context);
    if (selection == null) return;
    final prefs = await SharedPreferences.getInstance();

    if (selection == _Destination.local) {
      await prefs.setString(_typeKey, 'local');
      await prefs.remove(_folderUriKey);
      await prefs.remove(_folderNameKey);
    } else if (selection == _Destination.folder) {
      final result = await _channel.invokeMapMethod<String, String>('chooseFolder');
      if (result == null || result['uri'] == null) return;
      await prefs.setString(_typeKey, 'folder');
      await prefs.setString(_folderUriKey, result['uri']!);
      await prefs.setString(_folderNameKey, result['name'] ?? 'المجلد المحدد');
    } else {
      await prefs.setString(_typeKey, 'cloud');
      await prefs.remove(_folderUriKey);
      await prefs.remove(_folderNameKey);
    }
  }

  static Future<_Destination?> _showDestinationPicker(BuildContext context) {
    return showModalBottomSheet<_Destination>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('اختر مكان حفظ الملفات الناتجة')),
          ListTile(leading: const Icon(Icons.folder_copy_outlined), title: const Text('مجلد WE CUT على الهاتف'), subtitle: const Text('حفظ داخل مساحة التطبيق'), onTap: () => Navigator.pop(context, _Destination.local)),
          ListTile(leading: const Icon(Icons.folder_open_outlined), title: const Text('مجلد على الهاتف'), subtitle: const Text('اختيار مجلد عبر منتقي Android'), onTap: () => Navigator.pop(context, _Destination.folder)),
          ListTile(leading: const Icon(Icons.cloud_outlined), title: const Text('مزود تخزين سحابي'), subtitle: const Text('اختيار Google Drive أو أي مزود متاح'), onTap: () => Navigator.pop(context, _Destination.cloud)),
        ]),
      ),
    );
  }

  /// Copies the completed media to the remembered destination. Null means
  /// the user cancelled either picker; the source remains available locally.
  static Future<String?> save(BuildContext context, File source) async {
    final prefs = await SharedPreferences.getInstance();
    var type = prefs.getString(_typeKey);
    if (type == null) {
      final selection = await _showDestinationPicker(context);
      if (selection == null) return null;
      if (selection == _Destination.folder) {
        final result = await _channel.invokeMapMethod<String, String>('chooseFolder');
        if (result == null || result['uri'] == null) return null;
        await prefs.setString(_typeKey, 'folder');
        await prefs.setString(_folderUriKey, result['uri']!);
        await prefs.setString(_folderNameKey, result['name'] ?? 'المجلد المحدد');
        type = 'folder';
      } else {
        type = selection == _Destination.cloud ? 'cloud' : 'local';
        await prefs.setString(_typeKey, type);
      }
    }

    if (type == 'folder') {
      final uri = prefs.getString(_folderUriKey);
      if (uri == null) throw Exception('يرجى اختيار مجلد الحفظ من جديد.');
      await _channel.invokeMethod<void>('writeToFolder', {
        'treeUri': uri,
        'sourcePath': source.path,
        'fileName': p.basename(source.path),
        'mimeType': _mimeType(source.path),
      });
      return 'مجلد الهاتف: ${prefs.getString(_folderNameKey) ?? ''}';
    }

    if (type == 'cloud') {
      final uri = await _channel.invokeMethod<String>('createCloudFile', {
        'fileName': p.basename(source.path),
        'mimeType': _mimeType(source.path),
      });
      if (uri == null) return null;
      await _channel.invokeMethod<void>('writeToUri', {
        'uri': uri,
        'sourcePath': source.path,
      });
      return 'مزود التخزين الذي اخترته';
    }

    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory(p.join(docs.path, 'WE_CUT', 'exports'));
    await directory.create(recursive: true);
    if(!await source.exists()||await source.length()==0)throw const FormatException('الملف الناتج غير متاح.');
    var destination=source;
    if(!p.isWithin(directory.path,source.path)){
      final unique=await directory.createTemp('saved-');
      final part=File(p.join(unique.path,'copy.part'));
      try{
        await source.copy(part.path);
        if(await part.length()!=await source.length())throw const FormatException('تعذر نسخ الناتج كاملًا.');
        destination=await part.rename(p.join(unique.path,p.basename(source.path)));
      }catch(_){await unique.delete(recursive:true);rethrow;}
    }
    return 'مجلد WE CUT: ${destination.path}';
  }

  static String _mimeType(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.mp4': return 'video/mp4';
      case '.mov': return 'video/quicktime';
      case '.mkv': return 'video/x-matroska';
      case '.mp3': return 'audio/mpeg';
      case '.wav': return 'audio/wav';
      case '.m4a': return 'audio/mp4';
      case '.aac': return 'audio/aac';
      case '.flac': return 'audio/flac';
      case '.ogg': return 'audio/ogg';
      default: return 'application/octet-stream';
    }
  }
}

