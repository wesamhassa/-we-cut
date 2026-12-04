import 'dart:typed_data';

class WaveformPeaks {
  static List<double> fromPcm(Uint8List bytes, {int bins = 120}) {
    if (bins < 1 || bins > 1000 || bytes.length < 2 || bytes.length.isOdd) {
      throw const FormatException('Invalid PCM');
    }
    final data = ByteData.sublistView(bytes);
    final samples = bytes.length ~/ 2;
    final count = samples < bins ? samples : bins;
    final peaks = List<double>.filled(count, 0);
    for (var i = 0; i < samples; i++) {
      final bin = i * count ~/ samples;
      final amplitude = data.getInt16(i * 2, Endian.little).abs() / 32768;
      if (amplitude > peaks[bin]) peaks[bin] = amplitude;
    }
    return peaks;
  }
}
