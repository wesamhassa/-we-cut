import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'native_filter_policy.dart';
/// Trusted, parameter-only effect catalog. No arbitrary commands from packs.
enum VideoEffectKind {
  cinematic('سينمائي', 'لون', 'eq'),
  warm('ألوان دافئة', 'لون', 'colorbalance'),
  cool('ألوان باردة', 'لون', 'colorbalance'),
  monochrome('أبيض وأسود', 'لون', 'hue'),
  vintage('كلاسيكي', 'لون', 'colorchannelmixer'),
  saturate('ألوان زاهية', 'لون', 'eq'),
  light('إضاءة', 'تصحيح', 'eq'),
  contrast('تباين', 'تصحيح', 'eq'),
  sharp('حدة التفاصيل', 'تصحيح', 'unsharp'),
  blur('تمويه ناعم', 'إبداعي', 'gblur'),
  vignette('تظليل الحواف', 'إبداعي', 'vignette'),
  grain('حبيبات فيلم', 'إبداعي', 'noise');

  const VideoEffectKind(this.label, this.category, this._stableFilter);
  final String label, category, _stableFilter;
  String get filter => _stableFilter=='eq' ? NativeFilterPolicy.colorFilter : _stableFilter;

  String expression(int strength) {
    if (strength < 0 || strength > 100) throw const FormatException('Invalid strength');
    final x = strength / 100;
    String n(double v) => v.toStringAsFixed(4);
    return switch (this) {
      cinematic => NativeFilterPolicy.color(contrast:1+0.35*x,saturation:1-0.32*x,gamma:1-0.12*x),
      warm => 'colorbalance=rs=${n(0.15*x)}:gs=${n(0.04*x)}:bs=${n(-0.12*x)}:rm=${n(0.1*x)}:bm=${n(-0.08*x)}',
      cool => 'colorbalance=rs=${n(-0.11*x)}:bs=${n(0.15*x)}:rm=${n(-0.08*x)}:bm=${n(0.10*x)}',
      monochrome => 'hue=s=${n(1-x)}',
      vintage => 'colorchannelmixer=rr=${n(1-0.607*x)}:rg=${n(0.769*x)}:rb=${n(0.189*x)}:gr=${n(0.349*x)}:gg=${n(1-0.314*x)}:gb=${n(0.168*x)}:br=${n(0.272*x)}:bg=${n(0.534*x)}:bb=${n(1-0.869*x)}',
      saturate => NativeFilterPolicy.color(saturation:1+0.8*x),
      light => NativeFilterPolicy.color(brightness:0.16*x),
      contrast => NativeFilterPolicy.color(contrast:1+0.55*x),
      sharp => 'unsharp=5:5:${n(1.5*x)}:5:5:0',
      blur => 'gblur=sigma=${n(12*x)}',
      vignette => 'vignette=angle=${n(0.75*x)}',
      grain => 'noise=alls=${(35*x).round()}:allf=t+u',
    };
  }
}

class VideoEffectStep {
  const VideoEffectStep(this.kind, {this.strength = 60, this.startMs, this.endMs});
  final VideoEffectKind kind;
  final int strength;
  final int? startMs, endMs;
  VideoEffectStep withStrength(int value) => VideoEffectStep(kind,
      strength: value, startMs: startMs, endMs: endMs);
  VideoEffectStep withRange(int? start, int? end) => VideoEffectStep(kind,
      strength: strength, startMs: start, endMs: end);

  void validate(int sourceMs) {
    if (strength < 0 || strength > 100 || (startMs == null) != (endMs == null) ||
        (startMs != null && (startMs! < 0 || endMs! > sourceMs || endMs! - startMs! < 200))) {
      throw const FormatException('Invalid effect settings or range');
    }
  }

  String expression(int previewOffsetMs) {
    final base = kind.expression(strength);
    if (startMs == null) return base;
    // Timestamp after input seeking is local to the preview, not to source.
    final offset = (previewOffsetMs / 1000).toStringAsFixed(3);
    final start = (startMs! / 1000).toStringAsFixed(3), end = (endMs! / 1000).toStringAsFixed(3);
    return "$base:enable='gte(t+$offset,$start)*lt(t+$offset,$end)'";
  }
}

/// Reusable, data-only preset. Source-specific time ranges are intentionally
/// omitted, so a preset can be safely applied to a different source.
class EffectPreset {
  EffectPreset(this.name,List<VideoEffectStep> steps)
    : steps=List.unmodifiable(steps.map((s)=>VideoEffectStep(s.kind,strength:s.strength))) {
    if(name.trim().isEmpty||name.length>60||this.steps.isEmpty||this.steps.length>8||
        this.steps.any((s)=>s.strength<0||s.strength>100))throw const FormatException('Invalid preset');
  }
  final String name;
  final List<VideoEffectStep> steps;
  Map<String,dynamic> toJson()=>{'name':name,'steps':[
    for(final s in steps){'id':s.kind.name,'strength':s.strength},
  ]};
  factory EffectPreset.fromJson(Object? json){
    if(json is! Map<String,dynamic>||json['name'] is! String||json['steps'] is! List) {
      throw const FormatException('Invalid preset JSON');
    }
    final steps=<VideoEffectStep>[];
    for(final item in json['steps'] as List){
      if(item is! Map<String,dynamic>||item['id'] is! String||item['strength'] is! int){
        throw const FormatException('Invalid effect entry');
      }
      final kind=VideoEffectKind.values.where((k)=>k.name==item['id']);
      if(kind.isEmpty)throw const FormatException('Unknown effect');
      steps.add(VideoEffectStep(kind.first,strength:item['strength'] as int));
    }
    return EffectPreset(json['name'] as String,steps);
  }
}

class VideoEffectPlan {
  VideoEffectPlan({required this.source, required this.sourceMs,
    required List<VideoEffectStep> steps, this.previewStartMs, this.previewLengthMs = 8000})
      : steps = List.unmodifiable(steps);
  final String source;
  final int sourceMs, previewLengthMs;
  final int? previewStartMs;
  final List<VideoEffectStep> steps;

  int get durationMs => previewStartMs == null ? sourceMs
      : (sourceMs - previewStartMs!).clamp(0, previewLengthMs).toInt();

  void validate() {
    if (source.isEmpty || sourceMs < 200 || steps.isEmpty || steps.length > 8 ||
        previewLengthMs < 200 || previewLengthMs > 10000 ||
        (previewStartMs != null && (previewStartMs! < 0 || durationMs < 200))) {
      throw const FormatException('Invalid effect plan');
    }
    for (final step in steps) { step.validate(sourceMs); }
  }

  List<String> arguments(String output) {
    validate();
    if (output.isEmpty || output == source) throw const FormatException('Invalid output');
    final preview = previewStartMs != null;
    final filters = <String>['setpts=PTS-STARTPTS',
      for (final step in steps) if (step.strength > 0) step.expression(previewStartMs ?? 0),
      // Ensure even H.264 dimensions without changing the source aspect ratio.
      if (preview) "scale=w='min(iw,640)':h='min(ih,640)':force_original_aspect_ratio=decrease:force_divisible_by=2"
      else 'scale=trunc(iw/2)*2:trunc(ih/2)*2',
      'format=yuv420p',
    ];
    String sec(int ms) => (ms/1000).toStringAsFixed(3);
    return ['-y','-filter_threads','1',
      if (preview) ...['-ss',sec(previewStartMs!)], ...MediaIntakePolicy.inputOptions,'-i',source,
      if (preview) ...['-t',sec(durationMs)],
      '-map','0:v:0','-map','0:a:0?','-vf',filters.join(','),
      ...H264EncoderPolicy.arguments(crf:preview?29:21,preset:preview?'ultrafast':'veryfast',maxEdge:preview?640:0),'-c:a','aac','-b:a','192k','-movflags','+faststart',output];
  }
}

enum TransitionKind {
  cut('قطع مباشر',''), fade('تلاشي متداخل','fade'),
  black('تلاشي إلى الأسود','fadeblack'), white('تلاشي إلى الأبيض','fadewhite'),
  wipeLeft('مسح يسار','wipeleft'), wipeRight('مسح يمين','wiperight'),
  slideLeft('انزلاق يسار','slideleft'), slideRight('انزلاق يمين','slideright'),
  circle('فتح دائري','circleopen'), dissolve('ذوبان','dissolve');

  const TransitionKind(this.label, this.native);
  final String label, native;
}

class TransitionSpec {
  const TransitionSpec(this.kind, {this.durationMs = 600});
  final TransitionKind kind;
  final int durationMs;
  int get frames => kind == TransitionKind.cut ? 0 : (durationMs * 30 / 1000).round();
}

class TransitionClip {
  const TransitionClip(this.source, this.frames, this.hasAudio, {this.startFrame = 0});
  factory TransitionClip.fromMs(String source, int durationMs, bool hasAudio) =>
      TransitionClip(source, (durationMs * 30 / 1000).round(), hasAudio);
  final String source;
  final int frames, startFrame;
  final bool hasAudio;
}

class TransitionPlan {
  TransitionPlan({required List<TransitionClip> clips, required List<TransitionSpec> transitions,
    this.width = 1280, this.height = 720})
    : clips=List.unmodifiable(clips), transitions=List.unmodifiable(transitions);
  final List<TransitionClip> clips;
  final List<TransitionSpec> transitions;
  final int width, height;
  static const maxClips = 8;
  int get outputFrames => clips.fold(0,(sum,c)=>sum+c.frames) - transitions.fold(0,(sum,t)=>sum+t.frames);
  int get durationMs => (outputFrames * 1000 / 30).round();
  static String seconds(int frames) => (frames / 30).toStringAsFixed(6);

  void validate() {
    if (clips.length < 2 || clips.length > maxClips || transitions.length != clips.length-1 ||
        width < 144 || height < 144 || width > 1920 || height > 1920 || width.isOdd || height.isOdd ||
        clips.any((c)=>c.source.isEmpty || c.frames < 6 || c.startFrame < 0)) {
      throw const FormatException('Invalid transition project');
    }
    for (var i=0;i<transitions.length;i++) {
      final t = transitions[i];
      if (t.kind != TransitionKind.cut && (t.durationMs < 200 || t.durationMs > 2000 ||
          t.frames >= clips[i].frames || t.frames >= clips[i+1].frames)) {
        throw FormatException('Transition ${i+1} is too long');
      }
    }
    for(var i=1;i<clips.length-1;i++){
      if(transitions[i-1].frames+transitions[i].frames >= clips[i].frames){
        throw FormatException('Adjacent transitions overlap clip ${i+1}');
      }
    }
  }

  /// Render only the tail/head that surround one transition, at half dimensions.
  TransitionPlan previewAt(int index) {
    validate();
    if (index < 0 || index >= transitions.length) throw const FormatException('Invalid boundary');
    final first=clips[index], second=clips[index+1], spec=transitions[index];
    final wanted=spec.frames+45;
    final left=wanted.clamp(6,first.frames).toInt(),right=wanted.clamp(6,second.frames).toInt();
    int half(int v) => (v ~/ 4 * 2).clamp(144,1920).toInt();
    return TransitionPlan(clips:[
      TransitionClip(first.source,left,first.hasAudio,startFrame:first.startFrame+first.frames-left),
      TransitionClip(second.source,right,second.hasAudio,startFrame:second.startFrame),
    ],transitions:[spec],width:half(width),height:half(height));
  }

  List<String> arguments(String output) {
    validate();
    if(output.isEmpty || clips.any((c)=>c.source==output)) throw const FormatException('Invalid output');
    final args=<String>['-y','-filter_complex_threads','1'];
    final graph=<String>[];
    for(var i=0;i<clips.length;i++){
      final clip=clips[i], frames=clips[i].frames;
      final samples=frames*1600; // 48 kHz / 30 fps
      args.addAll([if(clip.startFrame>0)...['-ss',seconds(clip.startFrame)],...MediaIntakePolicy.inputOptions,'-i',clip.source]);
      graph.add('[$i:v:0]setpts=PTS-STARTPTS,scale=$width:$height:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=$width:$height:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p,tpad=stop_mode=clone:stop_duration=${seconds(frames)},trim=end_frame=$frames,setpts=PTS-STARTPTS,fps=30[v$i]');
      graph.add(clip.hasAudio
        ? '[$i:a:0]aresample=48000:async=1:first_pts=0,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo,apad,atrim=end_sample=$samples,asetpts=N/SR/TB[a$i]'
        : 'anullsrc=r=48000:cl=stereo,atrim=end_sample=$samples,aformat=sample_fmts=fltp,asetpts=N/SR/TB[a$i]');
    }
    var length=clips.first.frames, v='v0', a='a0';
    for(var i=1;i<clips.length;i++){
      final t=transitions[i-1], d=t.frames, nextV='mixv$i',nextA='mixa$i';
      if(t.kind==TransitionKind.cut){
        graph.add('[$v][$a][v$i][a$i]concat=n=2:v=1:a=1[cv$i][ca$i]');
        graph.add('[cv$i]setpts=PTS-STARTPTS,fps=30,format=yuv420p[$nextV]');
        graph.add('[ca$i]asetpts=N/SR/TB[$nextA]');
      } else {
        graph.add('[$v][v$i]xfade=transition=${t.kind.native}:duration=${seconds(d)}:offset=${seconds(length-d)}[xv$i]');
        graph.add('[xv$i]setpts=PTS-STARTPTS,fps=30,format=yuv420p[$nextV]');
        graph.add('[$a][a$i]acrossfade=d=${seconds(d)}:c1=tri:c2=tri[$nextA]');
      }
      length+=clips[i].frames-d;v=nextV;a=nextA;
    }
    return [...args,'-filter_complex',graph.join(';'),'-map','[$v]','-map','[$a]','-t',seconds(length),
      ...H264EncoderPolicy.arguments(crf:23,maxEdge:width>height?width:height,fps:30),'-pix_fmt','yuv420p','-c:a','aac','-b:a','192k',
      '-movflags','+faststart',output];
  }
}
