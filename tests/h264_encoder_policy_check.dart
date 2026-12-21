import '../lib/services/h264_encoder_policy.dart';

void check(bool value,String description) {
  if(!value)throw StateError(description);
}

void main() {
  final existing=H264EncoderPolicy.arguments(crf:23,useCandidate:false);
  check(existing.join(' ')=='-c:v libx264 -preset veryfast -crf 23','Stable profile unchanged');
  final proxy=H264EncoderPolicy.arguments(crf:27,preset:'ultrafast',fixedGop:true,useCandidate:false);
  check(proxy.join(' ')=='-c:v libx264 -preset ultrafast -crf 27 -g 30 -keyint_min 30 -sc_threshold 0','Stable proxy unchanged');
  final explicit=H264EncoderPolicy.arguments(crf:23,videoKbps:2500,useCandidate:true);
  check(explicit.contains('libopenh264')&&explicit.contains('2500k')&&
    !explicit.contains('-crf')&&!explicit.contains('-preset'),'Candidate rate options');
  final experimentProxy=H264EncoderPolicy.arguments(crf:27,preset:'ultrafast',
    maxEdge:640,fps:30,fixedGop:true,useCandidate:true);
  check(experimentProxy.contains('-g')&&!experimentProxy.contains('-keyint_min')&&
    !experimentProxy.contains('-sc_threshold')&&experimentProxy.contains('-allow_skip_frames'),'Candidate GOP options');
  int rate(int quality,int edge,int fps)=>H264EncoderPolicy.candidateKbps(crf:quality,maxEdge:edge,fps:fps);
  check(rate(18,1920,30)>rate(23,1920,30),'Quality ordering');
  check(rate(23,854,30)<rate(23,1920,30),'Resolution ordering');
  check(rate(23,1920,30)<rate(23,1920,60),'FPS ordering');
  check(rate(18,3840,60)<=30000&&rate(40,144,24)>=150,'Bitrate bounds');
  check(H264EncoderPolicy.maskArguments(useCandidate:true).contains('ffv1')&&
    H264EncoderPolicy.maskArguments(useCandidate:false).contains('0'),'Lossless mask paths');
  var rejected=false;
  try {H264EncoderPolicy.candidateKbps(crf:23,videoKbps:10);}
  on FormatException {rejected=true;}
  check(rejected,'Invalid target rejected');
  print('Stable and experimental H264 policy checks passed; active=${H264EncoderPolicy.name}');
}
