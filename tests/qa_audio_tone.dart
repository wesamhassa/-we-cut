import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Analyze the middle half-second of a one-second window of the 48 kHz mono signed-16 PCM test signal.
/// Phase is irrelevant (AAC delays the phase); compare energy at 440 Hz and
/// RMS relative to the decoded fixture. QA-only, never part of the app APK.
({double rms,double toneEnergy}) measureQaTone(Uint8List pcm) {
  const sampleRate=48000,start=12000,count=24000;
  if(pcm.length<(start+count)*2)throw const FormatException('QA PCM too short');
  final bytes=ByteData.sublistView(pcm);
  var squares=0.0,re=0.0,im=0.0;
  for(var i=0;i<count;i++){
    final sample=bytes.getInt16((start+i)*2,Endian.little).toDouble();
    final phase=2*math.pi*440*i/sampleRate;
    squares+=sample*sample;
    re+=sample*math.cos(phase);
    im+=sample*math.sin(phase);
  }
  final rms=math.sqrt(squares/count)/32768;
  final toneEnergy=squares==0?0.0:(2*(re*re+im*im)/(count*squares)).clamp(0.0,1.0).toDouble();
  return (rms:rms,toneEnergy:toneEnergy);
}

/// One half-second measurement per second, including the last second.
/// Read a bounded buffer, even on ten-minute runs.
Future<List<({double rms,double toneEnergy})>> measureQaWindows(File pcm,int seconds) async {
  final rows=<({double rms,double toneEnergy})>[];
  final reader=await pcm.open();
  try {
    for(var i=0;i<seconds;i++){
      rows.add(measureQaTone(await reader.read(96000)));
    }
    return rows;
  } finally {
    await reader.close();
  }
}
