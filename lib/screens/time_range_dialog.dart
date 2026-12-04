import 'package:flutter/material.dart';

Future<RangeValues?> editTimeRange(BuildContext context, RangeValues current, double maximum) async {
  String format(double ms) {
    final d = Duration(milliseconds: ms.round());
    return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}.${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
  }
  double? parse(String value) {
    var normalized = value.trim();
    for (var i = 0; i < 10; i++) {
      normalized = normalized.replaceAll('٠١٢٣٤٥٦٧٨٩'[i], '$i').replaceAll('۰۱۲۳۴۵۶۷۸۹'[i], '$i');
    }
    final parts = normalized.split(':');
    if (parts.length != 2) return null;
    final minutes = int.tryParse(parts[0]);
    final seconds = double.tryParse(parts[1]);
    if (minutes == null || minutes < 0 || seconds == null || !seconds.isFinite || seconds < 0 || seconds >= 60) return null;
    return ((minutes * 60 + seconds) * 1000).roundToDouble();
  }
  var start = format(current.start), end = format(current.end);
  String? error;
  return showDialog<RangeValues>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
    title: const Text('تحديد البداية والنهاية'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('اكتب الدقائق:الثواني، مثال 01:25 أو 01:25.500'),
      TextFormField(initialValue: start, onChanged: (v) => start = v, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'البداية')),
      TextFormField(initialValue: end, onChanged: (v) => end = v, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'النهاية')),
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
      FilledButton(onPressed: () {
        final a = parse(start), b = parse(end);
        if (a == null || b == null || b <= a || b > maximum) {
          refresh(() => error = 'تحقق من التوقيت: النهاية بعد البداية وضمن مدة الملف');
          return;
        }
        Navigator.pop(ctx, RangeValues(a, b));
      }, child: const Text('تطبيق')),
    ],
  )));
}
