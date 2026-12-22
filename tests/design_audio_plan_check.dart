import '../lib/services/design_audio_plan.dart';

void check(bool ok) {if(!ok)throw StateError('Design audio plan regression');}
void main() {
  const attrs=(start:1.25,end:3.5,delay:.75,volume:.5);
  String filter(bool mix)=>DesignAudioPlan.trackFilter(inputIndex:2,outputIndex:0,
    start:attrs.start,end:attrs.end,delay:attrs.delay,volume:attrs.volume,mix:mix);
  check(filter(true)=='[2:a:0]atrim=start=1.250:end=3.500,asetpts=PTS-STARTPTS,aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,volume=0.5000,adelay=750:all=1[a0]');
  check(!filter(false).contains('adelay'));
  check(DesignAudioPlan.combine(2,mix:true)=='[a0][a1]amix=inputs=2:duration=longest:normalize=1[outa]');
  check(DesignAudioPlan.combine(2,mix:false)=='[a0][a1]concat=n=2:v=0:a=1[outa]');
  check(DesignAudioPlan.combine(1,mix:false)=='[a0]anull[outa]');
  check(!DesignAudioPlan.trackFilter(inputIndex:0,outputIndex:0,start:1,end:0,delay:0,volume:1,mix:true).contains('end='));
  var rejected=0;
  for(final bad in [double.nan,-1.0,86401.0]) {
    try{DesignAudioPlan.trackFilter(inputIndex:0,outputIndex:0,start:bad,end:0,delay:0,volume:1,mix:true);}on FormatException{rejected++;}
  }
  try{DesignAudioPlan.trackFilter(inputIndex:0,outputIndex:0,start:2,end:1,delay:0,volume:1,mix:true);}on FormatException{rejected++;}
  check(rejected==4);
  print('Design audio trim, delay, mixing and bounded numeric inputs verified.');
}
