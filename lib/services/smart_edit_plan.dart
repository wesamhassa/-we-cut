import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'dart:math' as math;
import 'layer_render_plan.dart';
import 'motion_tracker.dart';
import 'native_filter_policy.dart';

enum KeyScreen {green,blue}
enum SmartBackdrop {dark,white,blue,image}

class SmartEditPlan {
  const SmartEditPlan({required this.source,required this.sourceMs,required this.canvas,required this.hasAudio,
    this.stabilize=false,this.denoise=0,this.sharpness=0,this.deflicker=false,this.balance=0,
    this.keyScreen,this.backdrop=SmartBackdrop.dark,this.backgroundImage,this.similarity=.20,this.softness=.08,
    this.despill=true,this.track,this.previewStartMs});
  final String source;
  final int sourceMs;
  final LayerCanvas canvas;
  final bool hasAudio,stabilize,deflicker,despill;
  final double denoise,sharpness,balance,similarity,softness;
  final KeyScreen? keyScreen;
  final SmartBackdrop backdrop;
  final String? backgroundImage;
  final MotionTrack? track;
  final int? previewStartMs;
  int get offset=>previewStartMs??0;
  int get durationMs=>previewStartMs==null?sourceMs:math.min(6000,sourceMs-offset);
  bool get hasEdit=>stabilize||denoise>0||sharpness>0||deflicker||balance!=0||keyScreen!=null||track!=null;
  Set<String> get requiredFilters=>{
    if(stabilize)'deshake',if(denoise>0)NativeFilterPolicy.denoiseFilter,if(sharpness>0)'unsharp',
    if(deflicker)'deflicker',if(balance!=0)NativeFilterPolicy.colorFilter,
    if(keyScreen!=null)...{'chromakey','overlay',if(despill)'despill'},
    if(track!=null)...{'sendcmd','drawbox'}
  };
  void validate(){
    bool between(double v,double low,double high)=>v.isFinite&&v>=low&&v<=high;
    if(source.isEmpty||sourceMs<200||offset<0||durationMs<200||canvas.width<72||canvas.height<72||
      canvas.width>1920||canvas.height>1920||canvas.width.isOdd||canvas.height.isOdd||
      !between(denoise,0,1)||!between(sharpness,0,1)||!between(balance,-1,1)||
      !between(similarity,.01,.6)||!between(softness,0,.4)||
      (keyScreen!=null&&backdrop==SmartBackdrop.image&&(backgroundImage==null||backgroundImage!.isEmpty))||
      stabilize&&track!=null||!hasEdit)throw const FormatException('Invalid smart edit');
    track?.validate();
    if(track!=null&&(track!.analyzedMs>sourceMs||track!.points.length<2)){
      throw const FormatException('Tracking did not find enough reliable frames');
    }
  }
  static String _n(double x)=>x.toStringAsFixed(5);
  static String _sec(int ms)=>(ms/1000).toStringAsFixed(3);

  String? _trackingFilter(int w,int h){
    final motion=track;
    if(motion==null||motion.endMs<=offset)return null;
    final end=math.min(motion.endMs-offset,durationMs);
    final relevant=motion.points.where((p)=>p.ms<=offset).toList();
    final initial=relevant.isEmpty?motion.points.first:relevant.last;
    int x(TrackPoint p)=>(p.x*w/TrackRegion.frameWidth).round();
    int y(TrackPoint p)=>(p.y*h/TrackRegion.frameHeight).round();
    final bw=(motion.region.width*w/TrackRegion.frameWidth).round();
    final bh=(motion.region.height*h/TrackRegion.frameHeight).round();
    final commands=<String>[];
    for(final p in motion.points){
      if(p.ms<=offset||p.ms>=offset+durationMs)continue;
      final t=_sec(p.ms-offset);
      commands.add('$t drawbox@tracked x ${x(p)}');
      commands.add('$t drawbox@tracked y ${y(p)}');
    }
    return "${commands.isEmpty?'':"sendcmd=c='${commands.join(';')}',"}drawbox@tracked=x=${x(initial)}:y=${y(initial)}:w=$bw:h=$bh:c=yellow:t=${math.max(2,w~/320)}:enable='lt(t,${_sec(end)})'";
  }

  List<String> arguments(String output,{int encoderThreads=2}){
    validate();
    if(encoderThreads<1||encoderThreads>2)throw const FormatException('Invalid thread budget');
    if(output.isEmpty||output==source||output==backgroundImage)throw const FormatException('Invalid output');
    final preview=previewStartMs!=null;
    final size=preview?canvas.half():canvas;
    final w=size.width,h=size.height,d=_sec(durationMs);
    final args=<String>['-y','-filter_complex_threads','1','-threads','1',if(preview)...['-ss',_sec(offset)],...MediaIntakePolicy.inputOptions,'-i',source];
    final filters=<String>[
      'setpts=PTS-STARTPTS','scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2',
      'pad=$w:$h:(ow-iw)/2:(oh-ih)/2','setsar=1','fps=30','format=yuv420p',
      if(stabilize)'deshake=rx=16:ry=16:edge=mirror',
      if(deflicker)'deflicker=size=5:mode=median',
      if(denoise>0)NativeFilterPolicy.denoise(denoise),
      if(balance!=0)NativeFilterPolicy.color(brightness:balance*.08,contrast:1+balance*.12,saturation:1+balance*.10,precision:5),
      if(sharpness>0)'unsharp=5:5:${_n(sharpness*1.1)}:5:5:0',
      'tpad=stop_mode=clone:stop_duration=$d','trim=duration=$d',
    ];
    final graph=<String>[];
    String video='base';
    graph.add('[0:v:0]${filters.join(',')}[base]');
    if(keyScreen!=null){
      final screen=keyScreen==KeyScreen.green?'green':'blue';
      final key=keyScreen==KeyScreen.green?'0x00ff00':'0x0000ff';
      graph.add("[base]format=yuva420p,chromakey=$key:${_n(similarity)}:${_n(softness)}${despill?',format=rgba,despill=type=$screen:mix=0.5,format=yuva420p':''}[fg]");
      if(backdrop==SmartBackdrop.image){
        args.addAll(['-threads','1','-loop','1','-framerate','30',...MediaIntakePolicy.inputOptions,'-i',backgroundImage!]);
        graph.add('[1:v:0]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1,fps=30,format=yuv420p,trim=duration=$d[bg]');
      }else{
        final color=switch(backdrop){SmartBackdrop.dark=>'0x16202b',SmartBackdrop.white=>'white',SmartBackdrop.blue=>'0x0066bb',SmartBackdrop.image=>throw StateError('Invalid background')};
        graph.add('color=c=$color:s=${w}x$h:r=30:d=$d,format=yuv420p[bg]');
      }
      graph.add('[bg][fg]overlay=shortest=1:format=yuv420[composite]');
      video='composite';
    }
    final tracking=_trackingFilter(w,h);
    if(tracking!=null){graph.add('[$video]$tracking[tracked]');video='tracked';}
    if(hasAudio)graph.add('[0:a:0]aresample=48000:async=1:first_pts=0,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo,apad=whole_len=${durationMs*48},atrim=end_sample=${durationMs*48},asetpts=PTS-STARTPTS[a]');
    return [...args,'-filter_complex',graph.join(';'),'-map','[$video]',
      if(hasAudio)...['-map','[a]','-c:a','aac','-b:a','192k']else '-an','-t',d,
      ...H264EncoderPolicy.arguments(crf:preview?29:21,preset:preview?'ultrafast':'veryfast',maxEdge:w>h?w:h,fps:30),
      '-threads','$encoderThreads','-pix_fmt','yuv420p','-movflags','+faststart',output];
  }
}
