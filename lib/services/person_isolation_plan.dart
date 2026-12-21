import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'dart:math' as math;
import 'layer_render_plan.dart';

enum PersonBackground {blur,dark,white,image}

enum PersonQuality {
  economy(192,10,2),balanced(256,15,2),detail(256,30,4);
  const PersonQuality(this.maskEdge,this.fps,this.encoderThreads);
  final int maskEdge,fps,encoderThreads;
}

/// A contiguous, frame-aligned inference interval, not an exported clip.
class PersonMaskBatch {
  const PersonMaskBatch(this.index,this.offsetMs,this.durationMs);
  final int index,offsetMs,durationMs;
  String get fileName=>'mask_${index.toString().padLeft(4,'0')}.mkv';
  int frames(int fps)=>(durationMs*fps+999)~/1000;
}

class PersonIsolationPlan {
  const PersonIsolationPlan({required this.source,required this.sourceMs,required this.canvas,required this.hasAudio,
    required this.startMs,required this.durationMs,this.preview=false,this.background=PersonBackground.blur,
    this.backgroundImage,this.threshold=.5,this.feather=.12,this.blurStrength=.6,this.quality=PersonQuality.balanced});
  Map<String,dynamic> toJson()=>{'source':source,'sourceMs':sourceMs,'width':canvas.width,'height':canvas.height,
    'hasAudio':hasAudio,'startMs':startMs,'durationMs':durationMs,'preview':preview,'background':background.name,
    'backgroundImage':backgroundImage,'threshold':threshold,'feather':feather,'blurStrength':blurStrength,'quality':quality.name};
  factory PersonIsolationPlan.fromJson(Map<String,dynamic> data){
    final plan=PersonIsolationPlan(source:data['source'] as String,sourceMs:data['sourceMs'] as int,
      canvas:LayerCanvas(data['width'] as int,data['height'] as int),hasAudio:data['hasAudio'] as bool,
      startMs:data['startMs'] as int,durationMs:data['durationMs'] as int,preview:data['preview'] as bool,
      background:PersonBackground.values.byName(data['background'] as String),backgroundImage:data['backgroundImage'] as String?,
      threshold:(data['threshold'] as num).toDouble(),feather:(data['feather'] as num).toDouble(),
      blurStrength:(data['blurStrength'] as num).toDouble(),quality:PersonQuality.values.byName(data['quality'] as String));
    plan.validate();return plan;
  }
  static const maxDurationMs=600000,previewMaxMs=6000,batchMs=8000;
  final PersonQuality quality;
  int get maskFps=>quality.fps;
  final String source;
  final int sourceMs,startMs,durationMs;
  final LayerCanvas canvas;
  final bool hasAudio,preview;
  final PersonBackground background;
  final String? backgroundImage;
  final double threshold,feather,blurStrength;
  int get frameCount=>(durationMs*maskFps+999)~/1000;
  int get _batchCount {
    final whole=durationMs~/batchMs,tail=durationMs%batchMs;
    // Avoid an independent seek for a tail shorter than half a second.
    return math.max(1,whole+(tail>=500?1:0));
  }
  List<PersonMaskBatch> get batches {
    validate();
    return List.unmodifiable(List.generate(_batchCount,(i){
      final offset=i*batchMs;
      return PersonMaskBatch(i,offset,i==_batchCount-1?durationMs-offset:batchMs);
    }));
  }
  LayerCanvas get maskCanvas{
    final largest=math.max(canvas.width,canvas.height);
    int dimension(int value)=>math.max(32,(value*quality.maskEdge/largest/2).round()*2);
    return LayerCanvas(dimension(canvas.width),dimension(canvas.height));
  }
  LayerCanvas get outputCanvas=>preview?canvas.half():canvas;
  int get rawBytes=>maskCanvas.width*maskCanvas.height*3*frameCount;
  int get maskBytes=>rawBytes~/3;
  int rawBytesFor(PersonMaskBatch batch)=>maskCanvas.width*maskCanvas.height*3*batch.frames(maskFps);
  int maskBytesFor(PersonMaskBatch batch)=>rawBytesFor(batch)~/3;
  int get peakBatchBytes {
    final largest=batches.map((b)=>b.durationMs).reduce(math.max);
    return maskCanvas.width*maskCanvas.height*4*((largest*maskFps+999)~/1000);
  }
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
  void _validateBatch(PersonMaskBatch batch){
    if(batch.index<0||batch.index>=_batchCount||batch.offsetMs!=batch.index*batchMs||batch.offsetMs>=durationMs||
      batch.durationMs!=(batch.index==_batchCount-1?durationMs-batch.offsetMs:batchMs))throw const FormatException('Invalid mask batch');
  }
  String _fit(LayerCanvas size)=>'scale=${size.width}:${size.height}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=${size.width}:${size.height}:(ow-iw)/2:(oh-ih)/2,setsar=1';
  void _checkPath(String output){
    if(output.isEmpty||output==source||output==backgroundImage)throw const FormatException('Invalid output path');
  }
  List<String> extractionArguments(String output,{PersonMaskBatch? batch}){
    validate();_checkPath(output);
    if(batch==null&&_batchCount>1)throw const FormatException('Long selection requires a mask batch');
    final part=batch??PersonMaskBatch(0,0,durationMs);
    _validateBatch(part);
    // A trailing partial frame needs one mask, even if shorter than 1/fps.
    final d=_sec(part.durationMs);
    return ['-y','-filter_threads','1','-threads','${quality.encoderThreads}','-ss',_sec(startMs+part.offsetMs),...MediaIntakePolicy.inputOptions,'-i',source,'-map','0:v:0','-an','-vf',
      'setpts=PTS-STARTPTS,${_fit(maskCanvas)},tpad=stop_mode=clone:stop_duration=$d,fps=$maskFps,trim=duration=${(part.frames(maskFps)/maskFps).toStringAsFixed(6)},format=rgb24',
      '-frames:v','${part.frames(maskFps)}','-threads','1','-f','rawvideo',output];
  }

  /// Lossless, full-range luma archive, kept at model resolution.
  List<String> maskCompressionArguments(PersonMaskBatch batch,String mask,String output){
    validate();_validateBatch(batch);_checkPath(mask);_checkPath(output);
    if(mask==output)throw const FormatException('Mask archive overwrites source');
    final m=maskCanvas;
    return ['-y','-f','rawvideo','-pixel_format','gray','-video_size','${m.width}x${m.height}',
      '-framerate','$maskFps','-protocol_whitelist','file','-i',mask,'-map','0:v:0','-an','-frames:v','${batch.frames(maskFps)}',
      ...H264EncoderPolicy.maskArguments(),
      '-threads','1','-f','matroska',output];
  }
  String maskManifest(){
    validate();
    return 'ffconcat version 1.0\n'+batches.map((b)=>
      'file ${b.fileName}\nduration ${(b.frames(maskFps)/maskFps).toStringAsFixed(6)}\n').join();
  }

  List<String> arguments(String mask,String output,{bool compressed=false}){
    validate();_checkPath(output);_checkPath(mask);
    if(mask==output)throw const FormatException('Mask and output must be different');
    final d=_sec(durationMs),w=outputCanvas.width,h=outputCanvas.height;
    final m=maskCanvas;
    final args=<String>['-y','-filter_complex_threads','1','-threads','${quality.encoderThreads}','-ss',_sec(startMs),...MediaIntakePolicy.inputOptions,'-i',source,
      if(compressed)...['-f','concat','-safe','1','-protocol_whitelist','file','-i',mask]else...['-f','rawvideo','-pixel_format','gray','-video_size','${m.width}x${m.height}','-framerate','$maskFps','-protocol_whitelist','file','-i',mask]];
    final graph=<String>[
      '[0:v:0]setpts=PTS-STARTPTS,${_fit(outputCanvas)},fps=30,format=yuv420p,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d[base]',
      '[1:v:0]setpts=PTS-STARTPTS,scale=$w:$h:flags=bilinear${compressed?":in_range=full:out_range=full":""},format=gray,fps=30,tpad=stop_mode=clone:stop_duration=$d,trim=duration=$d[mask]',
    ];
    if(background==PersonBackground.blur){
      graph.add('[base]split=2[fg0][blur0]');
      final sigma=(math.min(w,h)*.045*blurStrength).clamp(2.0,42.0).toStringAsFixed(2);
      graph.add('[blur0]gblur=sigma=$sigma:steps=2[bg]');
    }else{
      graph.add('[base]null[fg0]');
      if(background==PersonBackground.image){
        args.addAll(['-loop','1','-framerate','30',...MediaIntakePolicy.inputOptions,'-i',backgroundImage!]);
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
      '-t',d,...H264EncoderPolicy.arguments(crf:preview?29:21,preset:preview||quality==PersonQuality.economy?'ultrafast':'veryfast',maxEdge:w>h?w:h,fps:30),
      '-threads','${quality.encoderThreads}','-pix_fmt','yuv420p','-movflags','+faststart',output];
  }
}
