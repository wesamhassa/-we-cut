import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'qa_audio_tone.dart';

void require(bool condition,String message){if(!condition)throw StateError(message);}
Uint8List signal(double frequency,double gain,double phase){
  final data=ByteData(48000*2);
  for(var i=0;i<48000;i++){
    data.setInt16(i*2,(gain*32767*math.sin(2*math.pi*frequency*i/48000+phase)).round(),Endian.little);
  }
  return data.buffer.asUint8List();
}
Future<void> main() async {
  final original=measureQaTone(signal(440,.125,0));
  final shifted=measureQaTone(signal(440,.125,1.7));
  require(original.toneEnergy>.999&&shifted.toneEnergy>.999,'Phase-safe tone');
  require((shifted.rms/original.rms-1).abs()<.001,'Unchanged amplitude');
  final silence=measureQaTone(signal(440,0,0));
  require(silence.rms==0&&silence.toneEnergy==0,'Reject silence');
  final wrong=measureQaTone(signal(880,.125,0));
  require(wrong.toneEnergy<.01,'Reject wrong tone');
  final gain=measureQaTone(signal(440,.0625,0));
  require((gain.rms/original.rms-.5).abs()<.001,'Detect amplitude loss');
  try{
    measureQaTone(Uint8List(4));
    throw StateError('Accepted truncated PCM');
  }on FormatException{}
  final dir=await Directory.systemTemp.createTemp('tone_check_');
  try {
    final file=File('${dir.path}/audio.pcm');
    final stream=file.openWrite();
    for(var i=0;i<60;i++){stream.add(signal(i==59?880:440,.125,.1));}
    await stream.close();
    final windows=await measureQaWindows(file,60);
    require(windows.length==60&&windows.first.toneEnergy>.999&&windows.last.toneEnergy<.01,'Late signal corruption missed');
    try{await measureQaWindows(file,61);throw StateError('Short recording accepted');}on FormatException{}
  } finally {await dir.delete(recursive:true);}
  print('QA audio tone: phase, signal, gain, silence and truncation checks passed.');
}
