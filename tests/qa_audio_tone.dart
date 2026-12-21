import 'dart:math' as math;
import 'dart:typed_data';

/// Analyze central half-second of the 48 kHz mono signed-16 PCM test signal.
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
