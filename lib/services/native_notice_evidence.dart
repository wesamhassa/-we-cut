import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Expose the exact native notices already inside the APK. Reading is lazy
/// so the startup path does not parse or duplicate the notice assets.
class NativeNoticeEntry {
  const NativeNoticeEntry(this.path,this.text,this.sha256,this.byteCount);
  final String path,text,sha256;
  final int byteCount;
}

class NativeNoticeEvidence {
  NativeNoticeEvidence._(this.coordinate,this.aarSha256,this.entries);
  final String coordinate,aarSha256;
  final List<NativeNoticeEntry> entries;
  static const channel=MethodChannel('com.wecut/native_notices');
  static const packageLabel='FFmpeg — إشعارات المكتبات الأصلية';

  static Future<NativeNoticeEvidence?> load() async {
    final Map<String,dynamic>? data;
    try {
      data=await channel.invokeMapMethod<String,dynamic>('read');
    } on MissingPluginException {
      return null;
    }
    if(data==null)return null;
    final coordinate=data['coordinate'],sha=data['aar_sha256'],rows=data['entries'];
    if(coordinate is! String||sha is! String||!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)
        ||rows is! List||rows.isEmpty||rows.length>512){
      throw const FormatException('Invalid native notice evidence');
    }
    final entries=<NativeNoticeEntry>[];
    final seen=<String>{};
    var bytes=0;
    for(final row in rows){
      if(row is! Map)throw const FormatException('Invalid native notice entry');
      final path=row['path'],text=row['text'],hash=row['sha256'],count=row['bytes'];
      if(path is! String||path.isEmpty||!seen.add(path)||text is! String||
          hash is! String||!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)||count is! int||count<0){
        throw const FormatException('Invalid native notice entry');
      }
      bytes+=count;
      if(bytes>8*1024*1024)throw const FormatException('Native notice size limit');
      entries.add(NativeNoticeEntry(path,text,hash,count));
    }
    return NativeNoticeEvidence._(coordinate,sha,List.unmodifiable(entries));
  }

  static Stream<LicenseEntry> licenseEntries() async* {
    final NativeNoticeEvidence? evidence;
    try {
      evidence=await load();
    } catch (_) {
      yield LicenseEntryWithLineBreaks([packageLabel],
        'تعذر التحقق من إشعارات المكتبات الأصلية المضمّنة في هذا البناء. لا يُعدّ ذلك اعتمادًا للتوزيع.');
      return;
    }
    if(evidence==null){
      yield LicenseEntryWithLineBreaks([packageLabel],
        'لم تتوفر حزمة إشعارات FFmpeg الأصلية المتحقَّق منها في هذا البناء. لا يُعدّ ذلك اعتمادًا للتوزيع.');
      return;
    }
    yield LicenseEntryWithLineBreaks([packageLabel],
      'المكتبة: ${evidence.coordinate}\nSHA-256 AAR: ${evidence.aarSha256}\n'
      'الملفات المضمّنة: ${evidence.entries.length}\n'
      'إشعارات المصادر وأصحاب الحقوق أدناه. لا يعني عرضها وحده اكتمال شروط التوزيع.');
    for(final entry in evidence.entries){
      yield LicenseEntryWithLineBreaks([packageLabel],'${entry.path}\n\n${entry.text}');
    }
  }
}
