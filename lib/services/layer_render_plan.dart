import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'dart:math' as math;

/// Position is a fraction of the remaining canvas, size is a fraction of
/// the canvas bounding box. Values are independently interpolated over time.
class LayerTransform {
  const LayerTransform(this.x,this.y,this.size);
  final double x,y,size;
  void validate(){
    if(!x.isFinite||!y.isFinite||!size.isFinite||x<0||x>1||y<0||y>1||size<0.10||size>1){
      throw const FormatException('Invalid layer transform');
    }
  }
  LayerTransform withValues({double? x,double? y,double? size})=>
    LayerTransform(x??this.x,y??this.y,size??this.size);
  LayerTransform at(LayerTransform end,double fraction){
    final f=fraction.clamp(0.0,1.0).toDouble();
    return LayerTransform(x+(end.x-x)*f,y+(end.y-y)*f,size+(end.size-size)*f);
  }
}

class VisualLayer {
  const VisualLayer({required this.source,required this.isVideo,required this.startMs,required this.endMs,
    required this.from,required this.to,this.opacity=1,this.sourceDurationMs});
  final String source;
  final bool isVideo;
  final int startMs,endMs;
  final int? sourceDurationMs;
  final LayerTransform from,to;
  final double opacity;
  int get durationMs=>endMs-startMs;

  void validate(int baseMs){
    from.validate();to.validate();
    if(source.isEmpty||startMs<0||endMs>baseMs||durationMs<200||
      (isVideo&&(sourceDurationMs==null||sourceDurationMs!<durationMs))||
      !opacity.isFinite||opacity<0||opacity>1)throw const FormatException('Invalid visual layer');
  }
}

class AudioLayer {
  const AudioLayer({required this.source,required this.startMs,required this.endMs,
    required this.sourceDurationMs,this.gain=1});
  final String source;
  final int startMs,endMs,sourceDurationMs;
  final double gain;
  int get durationMs=>endMs-startMs;
  void validate(int baseMs){
    if(source.isEmpty||startMs<0||endMs>baseMs||durationMs<200||durationMs>sourceDurationMs||
      !gain.isFinite||gain<0||gain>2)throw const FormatException('Invalid audio layer');
  }
}

class LayerCanvas {
  const LayerCanvas(this.width,this.height);
  final int width,height;
  factory LayerCanvas.fromAspect(double ratio,{int maxEdge=1920}){
    if(!ratio.isFinite||ratio<=0)throw const FormatException('Invalid aspect ratio');
    int even(double v)=>(v/2).round()*2;
    return ratio>=1?LayerCanvas(maxEdge,math.max(144,even(maxEdge/ratio))):
      LayerCanvas(math.max(144,even(maxEdge*ratio)),maxEdge);
  }
  LayerCanvas half()=>LayerCanvas(math.max(72,width~/4*2),math.max(72,height~/4*2));
}

class LayerRenderPlan {
  LayerRenderPlan({required this.source,required this.sourceMs,required this.canvas,
    required this.baseHasAudio,required this.keepBaseAudio,required List<VisualLayer> visuals,
    required List<AudioLayer> audio,this.previewStartMs,this.previewLengthMs=6000}):
    visuals=List.unmodifiable(visuals),audio=List.unmodifiable(audio);
  final String source;
  final int sourceMs,previewLengthMs;
  final LayerCanvas canvas;
  final bool baseHasAudio,keepBaseAudio;
  final List<VisualLayer> visuals;
  final List<AudioLayer> audio;
  final int? previewStartMs;
  int get offset=>previewStartMs??0;
  int get durationMs=>previewStartMs==null?sourceMs:math.min(previewLengthMs,sourceMs-offset);
  int get intervalEnd=>offset+durationMs;
  bool overlaps(int start,int end)=>start<intervalEnd&&end>offset;
  bool get hasOutputAudio=>(baseHasAudio&&keepBaseAudio)||audio.any((l)=>overlaps(l.startMs,l.endMs));
  bool get hasVisual=>visuals.any((l)=>overlaps(l.startMs,l.endMs)&&l.opacity>0);

  void validate(){
    if(source.isEmpty||sourceMs<200||offset<0||durationMs<200||previewLengthMs<200||previewLengthMs>10000||
      canvas.width<72||canvas.height<72||canvas.width>3840||canvas.height>3840||canvas.width.isOdd||canvas.height.isOdd||
      visuals.length>6||audio.length>3||visuals.isEmpty&&audio.isEmpty)throw const FormatException('Invalid layer project');
    for(final l in visuals){l.validate(sourceMs);}
    for(final l in audio){l.validate(sourceMs);}
  }
  static String _sec(int ms)=>(ms/1000).toStringAsFixed(3);
  static String _n(double v)=>v.toStringAsFixed(5);
  static String _linear(double a,double b,String progress)=>'(${_n(a)}+${_n(b-a)}*$progress)';

  List<String> arguments(String output){
    validate();
    if(output.isEmpty||output==source||visuals.any((l)=>l.source==output)||audio.any((l)=>l.source==output)){
      throw const FormatException('Invalid output path');
    }
    final preview=previewStartMs!=null;
    final size=preview?canvas.half():canvas;
    final w=size.width,h=size.height,d=_sec(durationMs);
    final args=<String>['-y','-filter_complex_threads','1',if(preview)...['-ss',_sec(offset)],...MediaIntakePolicy.inputOptions,'-i',source];
    final graph=<String>[
      '[0:v:0]setpts=PTS-STARTPTS,scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=$w:$h:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d[base]',
    ];
    var input=1, video='base';
    for(final l in visuals){
      if(!overlaps(l.startMs,l.endMs)||l.opacity==0)continue;
      final start=math.max(l.startMs,offset),end=math.min(l.endMs,intervalEnd);
      final elapsed=start-l.startMs,localStart=start-offset,localEnd=end-offset,span=end-start;
      final index=input++;
      args.addAll([if(l.isVideo)...[if(elapsed>0)...['-ss',_sec(elapsed)]]
        else...['-loop','1','-framerate','30'],...MediaIntakePolicy.inputOptions,'-i',l.source]);
      final progress="clip((t+${_sec(elapsed)})/${_sec(l.durationMs)},0,1)";
      final factor=_linear(l.from.size,l.to.size,progress);
      final sw="max(2,trunc($w*$factor/2)*2)",sh="max(2,trunc($h*$factor/2)*2)";
      graph.add("[$index:v:0]setpts=PTS-STARTPTS,fps=30,format=rgba,colorchannelmixer=aa=${_n(l.opacity)},scale=w='$sw':h='$sh':force_original_aspect_ratio=decrease:force_divisible_by=2:eval=frame,format=yuva420p,trim=duration=${_sec(span)},setpts=PTS-STARTPTS+${_sec(localStart)}/TB[ov$index]");
      final clock="clip((t+${_sec(offset)}-${_sec(l.startMs)})/${_sec(l.durationMs)},0,1)";
      final x=_linear(l.from.x,l.to.x,clock),y=_linear(l.from.y,l.to.y,clock);
      final next='v$index';
      graph.add("[$video][ov$index]overlay=x='(W-w)*$x':y='(H-h)*$y':eval=frame:eof_action=pass:repeatlast=0:enable='gte(t,${_sec(localStart)})*lt(t,${_sec(localEnd)})'[$next]");
      video=next;
    }
    final tracks=<String>[];
    const format='aresample=48000:async=1:first_pts=0,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo';
    if(baseHasAudio&&keepBaseAudio){
      graph.add('[0:a:0]$format,apad,atrim=duration=$d,asetpts=PTS-STARTPTS[abase]');
      tracks.add('abase');
    }
    for(final l in audio){
      if(!overlaps(l.startMs,l.endMs))continue;
      final start=math.max(l.startMs,offset),end=math.min(l.endMs,intervalEnd);
      final index=input++,elapsed=start-l.startMs,delay=start-offset;
      args.addAll([if(elapsed>0)...['-ss',_sec(elapsed)],...MediaIntakePolicy.inputOptions,'-i',l.source]);
      graph.add('[$index:a:0]$format,atrim=duration=${_sec(end-start)},asetpts=PTS-STARTPTS,volume=${_n(l.gain)},adelay=$delay:all=1,apad,atrim=duration=$d[a$index]');
      tracks.add('a$index');
    }
    String? audioOut;
    if(tracks.isNotEmpty){
      if(tracks.length==1&&tracks.single=='abase'){audioOut='abase';}
      else{
        final joined=tracks.map((t)=>'[$t]').join();
        graph.add('${joined}amix=inputs=${tracks.length}:duration=longest:normalize=0,alimiter=limit=0.95:latency=1,atrim=duration=$d[aout]');
        audioOut='aout';
      }
    }
    return [...args,'-filter_complex',graph.join(';'),'-map','[$video]',
      if(audioOut!=null)...['-map','[$audioOut]','-c:a','aac','-b:a','192k']else '-an',
      '-t',d,...H264EncoderPolicy.arguments(crf:preview?29:21,preset:preview?'ultrafast':'veryfast',maxEdge:w>h?w:h,fps:30),
      '-pix_fmt','yuv420p','-movflags','+faststart',output];
  }
}
