import 'dart:math' as math;
import 'layer_render_plan.dart';

enum PersonBackground {blur,dark,white,image}

class PersonIsolationPlan {
  const PersonIsolationPlan({required this.source,required this.sourceMs,required this.canvas,required this.hasAudio,
    required this.startMs,required this.durationMs,this.preview=false,this.background=PersonBackground.blur,
    this.backgroundImage,this.threshold=.5,this.feather=.12,this.blurStrength=.6});
  static const maskFps=15,maxDurationMs=30000,previewMaxMs=6000,maxMaskEdge=256;
  final String source;
  final int sourceMs,startMs,durationMs;
  final LayerCanvas canvas;
  final bool hasAudio,preview;
  final PersonBackground background;
  final String? backgroundImage;
  final double threshold,feather,blurStrength;
  int get frameCount=>(durationMs*maskFps/1000).ceil();
  LayerCanvas get maskCanvas{
    final largest=math.max(canvas.width,canvas.height);
    int dimension(int value)=>math.max(32,(value*maxMaskEdge/largest/2).round()*2);
    return LayerCanvas(dimension(canvas.width),dimension(canvas.height));
  }
  LayerCanvas get outputCanvas=>preview?canvas.half():canvas;
  int get rawBytes=>maskCanvas.width*maskCanvas.height*3*frameCount;
  int get maskBytes=>rawBytes~/3;
  Set<String> get requiredFilters=>{'scale','pad','fps','tpad','trim','alphamerge','overlay',if(background==PersonBackground.blur)'gblur'};
  static String _sec(int ms)=>(ms/1000).toStringAsFixed(3);
  void validate(){
    bool range(double v,double a,double b)=>v.isFinite&&v>=a&&v<=b;
    if(source.isEmpty||sourceMs<200||startMs<0||durationMs<200||durationMs>maxDurationMs||
      (preview&&durationMs>previewMaxMs)||startMs+durationMs>sourceMs||
      canvas.width<72||canvas.height<72||canvas.width>1920||canvas.height>1920||canvas.width.isOdd||canvas.height.isOdd||
      !range(threshold,.25,.75)||!range(feather,.02,.25)||!range(blurStrength,.1,1)||
      background==PersonBackground.image&&(backgroundImage==null||backgroundImage!.isEmpty)){
      throw const FormatException('Invalid person isolation plan');
    }
  }
  String _fit(LayerCanvas size)=>'scale=${size.width}:${size.height}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=${size.width}:${size.height}:(ow-iw)/2:(oh-ih)/2,setsar=1';
  void _checkPath(String output){
    if(output.isEmpty||output==source||output==backgroundImage)throw const FormatException('Invalid output path');
  }
  List<String> extractionArguments(String output){
    validate();_checkPath(output);
    final d=_sec(durationMs);
    return ['-y','-ss',_sec(startMs),'-i',source,'-map','0:v:0','-an','-vf',
      'setpts=PTS-STARTPTS,${_fit(maskCanvas)},fps=$maskFps,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d,format=rgb24',
      '-frames:v','$frameCount','-threads','1','-f','rawvideo',output];
  }

  List<String> arguments(String mask,String output){
    validate();_checkPath(output);_checkPath(mask);
    if(mask==output)throw const FormatException('Mask and output must be different');
    final d=_sec(durationMs),w=outputCanvas.width,h=outputCanvas.height;
    final m=maskCanvas;
    final args=<String>['-y','-filter_complex_threads','1','-ss',_sec(startMs),'-i',source,
      '-f','rawvideo','-pixel_format','gray','-video_size','${m.width}x${m.height}','-framerate','$maskFps','-i',mask];
    final graph=<String>[
      '[0:v:0]setpts=PTS-STARTPTS,${_fit(outputCanvas)},fps=30,format=yuv420p,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d[base]',
      '[1:v:0]setpts=PTS-STARTPTS,scale=$w:$h:flags=bilinear,format=gray,fps=30,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d[mask]',
    ];
    if(background==PersonBackground.blur){
      graph.add('[base]split=2[fg0][blur0]');
      final sigma=(math.min(w,h)*.045*blurStrength).clamp(2.0,42.0).toStringAsFixed(2);
      graph.add('[blur0]gblur=sigma=$sigma:steps=2[bg]');
    }else{
      graph.add('[base]null[fg0]');
      if(background==PersonBackground.image){
        args.addAll(['-loop','1','-framerate','30','-i',backgroundImage!]);
        graph.add('[2:v:0]scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1,fps=30,format=yuv420p,trim=duration=$d[bg]');
      }else{
        final bg=background==PersonBackground.white?'white':'0x16202b';
        graph.add('color=c=$bg:s=${w}x$h:r=30:d=$d,format=yuv420p[bg]');
      }
    }
    graph.add('[fg0][mask]alphamerge[fg]');
    graph.add('[bg][fg]overlay=shortest=1:format=yuv420[v]');
    if(hasAudio)graph.add('[0:a:0]aresample=48000:async=1:first_pts=0,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo,apad,atrim=duration=$d,asetpts=PTS-STARTPTS[a]');
    return [...args,'-filter_complex',graph.join(';'),'-map','[v]',if(hasAudio)...['-map','[a]','-c:a','aac','-b:a','192k']else '-an',
      '-t',d,'-c:v','libx264','-preset',preview?'ultrafast':'veryfast','-crf',preview?'29':'21','-pix_fmt','yuv420p','-movflags','+faststart',output];
  }
}
