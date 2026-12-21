import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path_provider/path_provider.dart';
import 'waveform_peaks.dart';

class WaveformService {
  static Future<List<double>> extractRange(String input,Duration start,Duration duration) {
    if(start<Duration.zero||duration>const Duration(minutes:10))throw const FormatException('Unsupported range');
    return extract(input,duration,start:start);
  }
  static Future<List<double>> extract(String input, Duration duration,{Duration start=Duration.zero}) async {
    if (start < Duration.zero || duration <= Duration.zero || duration > const Duration(hours: 24)) {
      throw const FormatException('Unsupported duration');
    }
    final source = File(input);
    if (!await source.exists()) {
      throw const FormatException('Invalid audio path');
    }
    final root = await getTemporaryDirectory();
    final dir = await root.createTemp('wecut_wave_');
    try {
      final out = File(dir.path + '/audio.pcm');
      final seconds = duration.inMilliseconds / 1000;
      final session = await FFmpegKit.executeWithArguments(['-y','-ss',(start.inMilliseconds/1000).toStringAsFixed(3),'-i',input,
        '-t','$seconds','-map','0:a:0','-vn','-ac','1','-ar','1000','-f','s16le',out.path]);
      if (!ReturnCode.isSuccess(await session.getReturnCode()) || !await out.exists()) {
        throw const FormatException('Waveform extraction failed');
      }
      final length = await out.length();
      if (length > 173000000 || length < 2 || length.isOdd) throw const FormatException('Invalid PCM size');
      final bins = length ~/ 2 < 120 ? length ~/ 2 : 120;
      final result = <double>[];
      final reader = await out.open();
      try {
        final samples = length ~/ 2;
        for (var i = 0; i < bins; i++) {
          final start = i * samples ~/ bins;
          final end = (i + 1) * samples ~/ bins;
          await reader.setPosition(start * 2);
          var remaining = (end - start) * 2;
          var peak = 0.0;
          while (remaining > 0) {
            final bytes = await reader.read(remaining > 65536 ? 65536 : remaining);
            if (bytes.isEmpty) throw const FormatException('Truncated PCM');
            final p = WaveformPeaks.fromPcm(bytes, bins: 1).single;
            if (p > peak) peak = p;
            remaining -= bytes.length;
          }
          result.add(peak);
        }
      } finally { await reader.close(); }
      return result;
    } finally { await dir.delete(recursive: true); }
  }
}
