import 'dart:typed_data';
import '../lib/services/waveform_peaks.dart';
void main() {
  final data = ByteData(8);
  data.setInt16(0, 0, Endian.little);
  data.setInt16(2, 16384, Endian.little);
  data.setInt16(4, -32768, Endian.little);
  data.setInt16(6, 100, Endian.little);
  final p = WaveformPeaks.fromPcm(data.buffer.asUint8List(), bins:2);
  if (p.length != 2 || p[0] != .5 || p[1] != 1) throw StateError('Invalid peaks');
  var rejected = false;
  try { WaveformPeaks.fromPcm(Uint8List(3)); } on FormatException { rejected = true; }
  if (!rejected) throw StateError('Odd PCM accepted');
  print('Waveform PCM checks passed');
}
