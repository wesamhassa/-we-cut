import '../lib/services/native_filter_policy.dart';
import '../lib/services/effects_plan.dart';
import '../lib/services/smart_edit_plan.dart';
import '../lib/services/layer_render_plan.dart';
import '../lib/services/h264_encoder_policy.dart';

void check(bool v,String label){if(!v)throw StateError(label);}
void main(){
  final candidate=H264EncoderPolicy.candidate;
  check(NativeFilterPolicy.color(brightness:.16,useCandidate:false)=='eq=brightness=0.1600','stable color');
  check(NativeFilterPolicy.denoise(.5,useCandidate:false)=='hqdn3d=2.50000:1.75000:3.00000:2.25000','stable denoise');
  check(NativeFilterPolicy.color(useCandidate:true)=="lutyuv=y='val':u='val':v='val'",'identity');
  final lut=NativeFilterPolicy.color(contrast:1.35,saturation:.68,gamma:.88,useCandidate:true);
  check(lut.startsWith('lutyuv=')&&lut.contains('maxval-minval')&&lut.contains('0.6800'),'candidate LUT');
  check(NativeFilterPolicy.denoise(.25,useCandidate:true)=='nlmeans=s=2.25000:p=3:r=5:pc=3:rc=5','bounded denoise');
  for(final k in [VideoEffectKind.cinematic,VideoEffectKind.saturate,VideoEffectKind.light,VideoEffectKind.contrast]){
    final step=VideoEffectStep(k,startMs:200,endMs:1000);
    check(k.filter==(candidate?'lutyuv':'eq')&&step.expression(0).startsWith('${k.filter}=')
      &&step.expression(0).contains(":enable='gte(t+0.000,0.200)*lt(t+0.000,1.000)'"),'effect availability/range ${k.name}');
  }
  final plan=SmartEditPlan(source:'src.mp4',sourceMs:2000,canvas:const LayerCanvas(640,360),
      hasAudio:true,balance:.5,denoise:.5);
  check(plan.requiredFilters.containsAll(candidate?['lutyuv','nlmeans']:['eq','hqdn3d']),'smart advertised capabilities');
  final graph=plan.arguments('out.mp4').join(' ');
  check(candidate?graph.contains('lutyuv=')&&graph.contains('nlmeans=')&&!graph.contains('hqdn3d='):
    graph.contains('eq=')&&graph.contains('hqdn3d='),'smart chosen graph');
  final caps=NativeFilterPolicy.parseCapabilities('Filters:\n T.. = Timeline support\n TS. lutyuv V->V table\n T. nlmeans V->V denoiser\n .. overlay VV->V overlay\n ... anull A->A null\n unrelated output');
  check(caps.length==4&&caps.containsAll(['lutyuv','nlmeans','overlay','anull']),'old/new flag grammar');
  print('Native filter policy passed (candidate=$candidate)');
}
