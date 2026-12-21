import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'dart:math' as math;
import 'dart:convert';
import 'layer_render_plan.dart';
import 'effects_plan.dart';
import 'timeline_audio_processing.dart';

const timelineFps=30;
const timelineRate=48000;
const timelineSamplesPerFrame=1600;
const timelineMaxFrames=10*60*timelineFps;
const timelineMinFrames=6;
int timelineFrames(int ms)=>(ms*timelineFps/1000).round();
int timelineMs(int frames)=>(frames*1000/timelineFps).round();
String timelineSeconds(int frames)=>(frames/timelineFps).toStringAsFixed(6);

enum TimelineTrack {video,overlay,audio1,audio2}
enum TimelineCorner {topLeft,topRight,bottomLeft,bottomRight}
enum TimelineAspect {original,landscape,portrait,square}

/// Linear start/end keyframes for visual layers; all values are normalized.
class TimelineMotion {
  const TimelineMotion(this.from,this.to);
  final LayerTransform from,to;
  void validate(){from.validate();to.validate();}
  static Map<String,dynamic> _encode(LayerTransform t)=>{'x':t.x,'y':t.y,'size':t.size};
  static LayerTransform _decode(Map<String,dynamic> j)=>LayerTransform((j['x'] as num).toDouble(),(j['y'] as num).toDouble(),(j['size'] as num).toDouble());
  Map<String,dynamic> toJson()=>{'from':_encode(from),'to':_encode(to)};
  factory TimelineMotion.fromJson(Map<String,dynamic> j){
    final value=TimelineMotion(_decode(j['from'] as Map<String,dynamic>),_decode(j['to'] as Map<String,dynamic>));
    value.validate();return value;
  }
  TimelineMotion slice(double a,double b)=>TimelineMotion(from.at(to,a),from.at(to,b));
}
class TimelineTitle {
  const TimelineTitle({required this.id,required this.text,required this.startFrame,required this.endFrame,
    this.motion=const TimelineMotion(LayerTransform(.5,.85,.8),LayerTransform(.5,.85,.8)),this.gold=false,this.dark=true,this.opacity=1});
  final String id,text;
  final int startFrame,endFrame;
  final TimelineMotion motion;
  final bool gold,dark;
  final double opacity;
  int get length=>endFrame-startFrame;
  void validate(int duration){
    motion.validate();
    if(id.isEmpty||id.length>128||text.trim().isEmpty||text.length>240||startFrame<0||endFrame>duration||
      length<timelineMinFrames||!opacity.isFinite||opacity<0||opacity>1)throw const FormatException('عنوان غير صالح.');
  }
  TimelineTitle withValues({String? text,int? startFrame,int? endFrame,TimelineMotion? motion,bool? gold,bool? dark,double? opacity})=>
    TimelineTitle(id:id,text:text??this.text,startFrame:startFrame??this.startFrame,endFrame:endFrame??this.endFrame,
      motion:motion??this.motion,gold:gold??this.gold,dark:dark??this.dark,opacity:opacity??this.opacity);
  Map<String,dynamic> toJson()=>{'id':id,'text':text,'startFrame':startFrame,'endFrame':endFrame,'motion':motion.toJson(),
    'gold':gold,'dark':dark,'opacity':opacity};
  factory TimelineTitle.fromJson(Map<String,dynamic> j)=>TimelineTitle(id:j['id'] as String,text:j['text'] as String,
    startFrame:j['startFrame'] as int,endFrame:j['endFrame'] as int,motion:TimelineMotion.fromJson(j['motion'] as Map<String,dynamic>),
    gold:j['gold'] as bool,dark:j['dark'] as bool,opacity:(j['opacity'] as num).toDouble());
}
class TimelineClip {
  const TimelineClip({required this.id,required this.file,required this.label,required this.track,
    required this.sourceFrames,required this.inFrame,required this.outFrame,required this.hasAudio,
    this.startFrame=0,this.gain=1,this.corner=TimelineCorner.bottomRight,this.effect,this.effectStrength=60,
    this.transition=TransitionKind.cut,this.transitionFrames=0,this.motion,this.audioSettings=const TimelineAudioSettings()});
  final String id,file,label;
  final TimelineTrack track;
  final int sourceFrames,inFrame,outFrame,startFrame;
  final bool hasAudio;
  final double gain;
  final TimelineCorner corner;
  final VideoEffectKind? effect;
  final int effectStrength,transitionFrames;
  final TransitionKind transition;
  final TimelineMotion? motion;
  final TimelineAudioSettings audioSettings;
  int get length=>outFrame-inFrame;
  int get endFrame=>startFrame+length;
  TimelineClip withValues({String? id,int? inFrame,int? outFrame,int? startFrame,double? gain,TimelineCorner? corner,
    VideoEffectKind? effect,bool clearEffect=false,int? effectStrength,TransitionKind? transition,int? transitionFrames,
    TimelineMotion? motion,bool clearMotion=false,TimelineAudioSettings? audioSettings})=>
    TimelineClip(id:id??this.id,file:file,label:label,track:track,sourceFrames:sourceFrames,
      inFrame:inFrame??this.inFrame,outFrame:outFrame??this.outFrame,hasAudio:hasAudio,
      startFrame:startFrame??this.startFrame,gain:gain??this.gain,corner:corner??this.corner,
      effect:clearEffect?null:effect??this.effect,effectStrength:effectStrength??this.effectStrength,
      transition:transition??this.transition,transitionFrames:transitionFrames??this.transitionFrames,
      motion:clearMotion?null:motion??this.motion,audioSettings:audioSettings??this.audioSettings);
  void validate(){
    motion?.validate();audioSettings.validate();
    if(audioSettings.active&&(!hasAudio||track==TimelineTrack.overlay))throw const FormatException('لا يوجد صوت قابل للمعالجة في المقطع.');
    if(effectStrength<0||effectStrength>100||(effect!=null&&track!=TimelineTrack.video&&track!=TimelineTrack.overlay)||
      (motion!=null&&track!=TimelineTrack.overlay)||(transition==TransitionKind.cut?transitionFrames!=0:
      track!=TimelineTrack.video||transitionFrames<6||transitionFrames>60))throw const FormatException('إعدادات مؤثر أو انتقال غير صالحة.');
    if(id.isEmpty||id.length>128||file.isEmpty||file.length>4096||label.isEmpty||label.length>512||
      sourceFrames<timelineMinFrames||inFrame<0||outFrame>sourceFrames||length<timelineMinFrames||
      startFrame<0||gain<0||gain>2||!gain.isFinite||
      (track==TimelineTrack.video&&startFrame!=0)||
      ((track==TimelineTrack.audio1||track==TimelineTrack.audio2)&&!hasAudio)){
      throw const FormatException('بيانات المقطع غير صالحة.');
    }
  }
  Map<String,dynamic> toJson()=>{'id':id,'file':file,'label':label,'track':track.name,'sourceFrames':sourceFrames,
    'inFrame':inFrame,'outFrame':outFrame,'startFrame':startFrame,'hasAudio':hasAudio,'gain':gain,'corner':corner.name,'effect':effect?.name,'effectStrength':effectStrength,
    'transition':transition.name,'transitionFrames':transitionFrames,'motion':motion?.toJson(),'audioSettings':audioSettings.toJson()};
  factory TimelineClip.fromJson(Map<String,dynamic> j){
    final c=TimelineClip(id:j['id'] as String,file:j['file'] as String,label:j['label'] as String,
      track:TimelineTrack.values.byName(j['track'] as String),sourceFrames:j['sourceFrames'] as int,
      inFrame:j['inFrame'] as int,outFrame:j['outFrame'] as int,startFrame:j['startFrame'] as int,
      hasAudio:j['hasAudio'] as bool,gain:(j['gain'] as num).toDouble(),corner:TimelineCorner.values.byName(j['corner'] as String),
      effect:j['effect']==null?null:VideoEffectKind.values.byName(j['effect'] as String),effectStrength:(j['effectStrength']??60) as int,
      transition:TransitionKind.values.byName((j['transition']??'cut') as String),transitionFrames:(j['transitionFrames']??0) as int,
      motion:j['motion']==null?null:TimelineMotion.fromJson(j['motion'] as Map<String,dynamic>),
      audioSettings:j['audioSettings']==null?const TimelineAudioSettings():TimelineAudioSettings.fromJson(j['audioSettings'] as Map<String,dynamic>));
    c.validate();return c;
  }
}
class TimelinePlacement {
  const TimelinePlacement(this.clip,this.start);
  final TimelineClip clip;
  final int start;
  int get end=>start+clip.length;
}

/// Immutable frame-based edit decision list. Main video ripples; timed lanes
/// are absolute and must not overlap within their own lane or exceed the video.
class TimelineProject {
  TimelineProject({required List<TimelineClip> clips,List<TimelineTitle> titles=const [],this.aspect=TimelineAspect.original,this.master=const TimelineAudioMaster()}):
    clips=List.unmodifiable(clips),titles=List.unmodifiable(titles){validate();}
  final List<TimelineClip> clips;
  final List<TimelineTitle> titles;
  final TimelineAspect aspect;
  final TimelineAudioMaster master;
  List<TimelineClip> lane(TimelineTrack t)=>clips.where((c)=>c.track==t).toList();
  int get duration=>lane(TimelineTrack.video).fold(0,(a,c)=>a+c.length-c.transitionFrames);
  TimelineClip clip(String id)=>clips.firstWhere((c)=>c.id==id);
  List<TimelinePlacement> placements(TimelineTrack t){
    final list=lane(t);
    if(t!=TimelineTrack.video){list.sort((a,b)=>a.startFrame.compareTo(b.startFrame));return list.map((c)=>TimelinePlacement(c,c.startFrame)).toList();}
    var offset=0;
    final result=<TimelinePlacement>[];
    for(final c in list){offset-=c.transitionFrames;result.add(TimelinePlacement(c,offset));offset+=c.length;}
    return result;
  }
  TimelinePlacement placement(String id)=>placements(clip(id).track).firstWhere((p)=>p.clip.id==id);
  void validate(){
    master.validate();
    if(clips.isEmpty||clips.length>12||lane(TimelineTrack.video).isEmpty||lane(TimelineTrack.video).length>6||
      duration>timelineMaxFrames||clips.map((c)=>c.id).toSet().length!=clips.length)throw const FormatException('حتى 12 مقطعًا و6 مقاطع فيديو و10 دقائق لكل مشروع.');
    for(final c in clips){c.validate();}
    final main=lane(TimelineTrack.video);
    for(var i=0;i<main.length;i++){
      final incoming=main[i].transitionFrames,outgoing=i+1<main.length?main[i+1].transitionFrames:0;
      if((i==0&&incoming!=0)||incoming+outgoing>=main[i].length)throw const FormatException('مدة الانتقال تتجاوز المساحة المتاحة بين المقاطع.');
    }
    if(titles.length>4||{...clips.map((c)=>c.id),...titles.map((t)=>t.id)}.length!=clips.length+titles.length)throw const FormatException('حتى أربعة عناوين مستقلة.');
    var titleEnd=0;
    final sorted=[...titles]..sort((a,b)=>a.startFrame.compareTo(b.startFrame));
    for(final t in sorted){t.validate(duration);if(t.startFrame<titleEnd)throw const FormatException('العناوين في المسار نفسه لا تتداخل.');titleEnd=t.endFrame;}
    for(final t in TimelineTrack.values.where((t)=>t!=TimelineTrack.video)){
      var end=0;
      for(final pos in placements(t)){
        if(pos.start<end||pos.end>duration)throw const FormatException('المقطع يتداخل مع مقطع في المسار نفسه أو يتجاوز نهاية الفيديو.');
        end=pos.end;
      }
    }
  }
  TimelineProject withAspect(TimelineAspect value)=>TimelineProject(clips:clips,titles:titles,master:master,aspect:value);
  TimelineProject add(TimelineClip value)=>TimelineProject(clips:[...clips,value],titles:titles,master:master,aspect:aspect);
  TimelineProject replace(TimelineClip value){
    clip(value.id);
    return TimelineProject(clips:[for(final c in clips)c.id==value.id?value:c],titles:titles,master:master,aspect:aspect);
  }
  TimelineProject remove(String id){
    final c=clip(id);
    final list=clips.where((v)=>v.id!=id).toList();
    // First clip cannot have an incoming transition; other boundaries follow the incoming clip.
    if(c.track==TimelineTrack.video&&list.any((v)=>v.track==TimelineTrack.video)){
      final first=list.indexWhere((v)=>v.track==TimelineTrack.video);
      list[first]=list[first].withValues(transition:TransitionKind.cut,transitionFrames:0);
    }
    return TimelineProject(clips:list,titles:titles,master:master,aspect:aspect);
  }
  TimelineProject split(String id,int playhead,String newId){
    final pos=placement(id),c=pos.clip;
    final delta=playhead-pos.start;
    if(delta<timelineMinFrames||delta>c.length-timelineMinFrames)throw const FormatException('ضع مؤشر التشغيل داخل المقطع واترك 0.2 ثانية على كل جانب.');
    final source=c.inFrame+delta;
    final first=c.withValues(outFrame:source,motion:c.motion?.slice(0,delta/c.length));
    final second=c.withValues(id:newId,inFrame:source,startFrame:c.track==TimelineTrack.video?0:playhead,
      transition:TransitionKind.cut,transitionFrames:0,motion:c.motion?.slice(delta/c.length,1));
    return TimelineProject(aspect:aspect,titles:titles,master:master,clips:[for(final item in clips)if(item.id==id)...[first,second]else item]);
  }
  TimelineProject reorderVideo(String id,int index){
    final c=clip(id);
    if(c.track!=TimelineTrack.video)throw const FormatException('ليس مقطع فيديو رئيسيًا.');
    final main=lane(TimelineTrack.video)..removeWhere((v)=>v.id==id);
    main.insert(index.clamp(0,main.length).toInt(),c);
    main[0]=main[0].withValues(transition:TransitionKind.cut,transitionFrames:0);
    return TimelineProject(clips:[...main,...clips.where((v)=>v.track!=TimelineTrack.video)],titles:titles,master:master,aspect:aspect);
  }
  int snappedStart(String id,int proposed,int playhead){
    final c=clip(id);
    final maxStart=duration-c.length;
    final clamped=proposed.clamp(0,maxStart).toInt();
    final candidates=<int>[0,maxStart,playhead,playhead-c.length];
    for(final t in TimelineTrack.values){
      for(final p in placements(t)){
        if(p.clip.id==id)continue;
        candidates.addAll([p.start,p.end,p.start-c.length,p.end-c.length]);
      }
    }
    var best=clamped, distance=6;
    for(final x in candidates){
      final d=(x-clamped).abs();
      if(x>=0&&x<=maxStart&&d<distance){best=x;distance=d;}
    }
    return best;
  }
  TimelineProject moveTimed(String id,int proposed,{required int playhead,bool snap=true}){
    final c=clip(id);
    if(c.track==TimelineTrack.video)throw const FormatException('استخدم إعادة ترتيب مسار الفيديو.');
    final start=snap?snappedStart(id,proposed,playhead):proposed;
    return replace(c.withValues(startFrame:start));
  }
  TimelineProject addTitle(TimelineTitle t)=>TimelineProject(clips:clips,titles:[...titles,t],master:master,aspect:aspect);
  TimelineProject replaceTitle(TimelineTitle t){
    if(!titles.any((v)=>v.id==t.id))throw const FormatException('Unknown title');
    return TimelineProject(clips:clips,titles:[for(final v in titles)v.id==t.id?t:v],master:master,aspect:aspect);
  }
  TimelineProject removeTitle(String id)=>TimelineProject(clips:clips,titles:titles.where((t)=>t.id!=id).toList(),master:master,aspect:aspect);
  TimelineProject withMaster(TimelineAudioMaster value)=>TimelineProject(clips:clips,titles:titles,master:value,aspect:aspect);
  Map<String,dynamic> toJson()=>{'version':1,'aspect':aspect.name,'master':master.toJson(),'clips':clips.map((c)=>c.toJson()).toList(),'titles':titles.map((t)=>t.toJson()).toList()};
  factory TimelineProject.fromJson(Map<String,dynamic> j){
    if(j['version']!=1)throw const FormatException('إصدار مشروع غير مدعوم.');
    final list=j['clips'] as List;
    if(list.length>12)throw const FormatException('Too many clips');
    final titles=(j['titles']??[]) as List;
    if(titles.length>4)throw const FormatException('Too many titles');
    return TimelineProject(clips:list.map((c)=>TimelineClip.fromJson(c as Map<String,dynamic>)).toList(),
      titles:titles.map((t)=>TimelineTitle.fromJson(t as Map<String,dynamic>)).toList(),
      master:j['master']==null?const TimelineAudioMaster():TimelineAudioMaster.fromJson(j['master'] as Map<String,dynamic>),aspect:TimelineAspect.values.byName(j['aspect'] as String));
  }
}
class TimelineHistory {
  TimelineHistory(this.current);
  TimelineProject current;
  final _past=<TimelineProject>[],_future=<TimelineProject>[];
  bool get canUndo=>_past.isNotEmpty;
  bool get canRedo=>_future.isNotEmpty;
  void push(TimelineProject next){
    if(identical(current,next))return;
    _past.add(current);if(_past.length>50)_past.removeAt(0);
    current=next;_future.clear();
  }
  void undo(){if(canUndo){_future.add(current);current=_past.removeLast();}}
  void redo(){if(canRedo){_past.add(current);current=_future.removeLast();}}
}

/// Preview-only video slice. Audio is deliberately read from the original
/// file, so proxy encoding cannot change the timeline's audio phase.
class TimelineProxyRequest {
  const TimelineProxyRequest(this.file,this.sourceStart,this.frames,this.maxEdge);
  final String file;
  final int sourceStart,frames,maxEdge;
  String get key=>jsonEncode([file,sourceStart,frames,maxEdge]);
  int get durationMs=>timelineMs(frames);
  void validate(){
    if(file.isEmpty||sourceStart<0||frames<=0||frames>10*timelineFps||maxEdge<144||maxEdge>720||maxEdge.isOdd){
      throw const FormatException('Invalid proxy slice');
    }
  }
  List<String> arguments(String output,{int encoderThreads=2}){
    validate();
    if(encoderThreads<1||encoderThreads>2)throw const FormatException('Invalid thread budget');
    if(output.isEmpty||output==file)throw const FormatException('Invalid proxy output');
    return ['-y','-filter_threads','1','-threads','1','-ss',timelineSeconds(sourceStart),'-t',timelineSeconds(frames+2),...MediaIntakePolicy.inputOptions,'-i',file,
      '-map','0:v:0','-an','-sn','-dn','-vf',
      "setpts=PTS-STARTPTS,fps=30:start_time=0,scale=w='min(iw,$maxEdge)':h='min(ih,$maxEdge)':force_original_aspect_ratio=decrease:force_divisible_by=2,setsar=1,format=yuv420p,tpad=stop_mode=clone:stop_duration=${timelineSeconds(frames)},trim=end_frame=$frames,settb=1/30,setpts=N,fps=30",
      '-frames:v','$frames',...H264EncoderPolicy.arguments(crf:27,preset:'ultrafast',maxEdge:maxEdge,fps:30,fixedGop:true),
      '-threads','$encoderThreads','-pix_fmt','yuv420p','-movflags','+faststart',output];
  }
}

/// All intervals, including preview slices, are in output frames. Every
/// video segment is normalized to 30 fps and each audio interval to 48 kHz.
class TimelineRenderPlan {
  TimelineRenderPlan({required this.project,required this.originalCanvas,this.previewStart,this.previewMaxEdge,this.audioBypass=false,this.previewFrameLimit=180});
  final TimelineProject project;
  final LayerCanvas originalCanvas;
  final int? previewStart,previewMaxEdge;
  final bool audioBypass;
  final int previewFrameLimit;
  bool get needsLoudnessAnalysis=>!preview&&project.master.target!=TimelineLoudnessTarget.off;
  bool get preview=>previewStart!=null;
  int get start=>previewStart??0;
  int get frames=>preview?math.min(previewFrameLimit,project.duration-start):project.duration;
  int get durationMs=>timelineMs(frames);
  LayerCanvas get canvas{
    final full=switch(project.aspect){
      TimelineAspect.original=>originalCanvas,TimelineAspect.landscape=>const LayerCanvas(1280,720),
      TimelineAspect.portrait=>const LayerCanvas(720,1280),TimelineAspect.square=>const LayerCanvas(960,960)};
    if(!preview)return full;
    final edge=previewMaxEdge;
    if(edge==null)return full.half();
    final scale=math.min(1.0,edge/math.max(full.width,full.height));
    int even(int v)=>math.max(72,(v*scale/2).floor()*2);
    return LayerCanvas(even(full.width),even(full.height));
  }
  void validate(){
    project.validate();
    if(previewFrameLimit<timelineMinFrames||previewFrameLimit>180||(!preview&&previewFrameLimit!=180)||(audioBypass&&!preview)||(previewMaxEdge!=null&&(!preview||previewMaxEdge!<144||previewMaxEdge!>720||previewMaxEdge!.isOdd))||
      start<0||frames<timelineMinFrames||start+frames>project.duration||
      canvas.width<72||canvas.height<72||canvas.width>1280||canvas.height>1280||canvas.width.isOdd||canvas.height.isOdd){
      throw const FormatException('نطاق معاينة أو أبعاد غير صالحة.');
    }
  }
  List<TimelineTitle> get visibleTitles=>project.titles.where((t)=>t.startFrame<start+frames&&t.endFrame>start&&t.opacity>0).toList();
  ({int start,int end}) get baseWindow{
    final main=project.placements(TimelineTrack.video);
    var a=start,b=start+frames;
    for(var i=1;i<main.length;i++){
      final left=main[i].start,right=main[i-1].end;
      if(a>left&&a<right)a=left;
      if(b>left&&b<right)b=right;
    }
    return (start:a,end:b);
  }
  int get proxyEdge=>math.max(144,math.min(720,math.max(canvas.width,canvas.height)));
  TimelineProxyRequest _request(TimelineClip clip,int offset,int count)=>TimelineProxyRequest(clip.file,clip.inFrame+offset,count,proxyEdge);
  List<TimelineProxyRequest> get proxyRequests{
    if(!preview)return const [];
    validate();
    final window=baseWindow,requests=<String,TimelineProxyRequest>{};
    void add(TimelinePlacement p,int a,int b){
      final left=math.max(p.start,a),right=math.min(p.end,b);
      if(right<=left)return;
      final r=_request(p.clip,left-p.start,right-left);
      r.validate();requests[r.key]=r;
    }
    for(final p in project.placements(TimelineTrack.video)){add(p,window.start,window.end);}
    for(final p in project.placements(TimelineTrack.overlay)){add(p,start,start+frames);}
    return requests.values.toList();
  }
  /// One audio graph shared by preview, full export and loudness analysis.
  /// Stateful filters receive up to half a second of clip-local preroll.
  String _buildAudioGraph(List<String> filters,int Function(TimelineClip,int,int) addInput){
    final window=baseWindow,spans=<({int start,int end,String label})>[];
    var serial=0;
    String clipAudio(TimelineClip c,int offset,int count){
      final label='snd${serial++}',samples=count*timelineSamplesPerFrame;
      if(!c.hasAudio){
        filters.add('anullsrc=r=48000:cl=stereo,atrim=end_sample=$samples,aformat=sample_fmts=fltp,asetpts=N/SR/TB[$label]');
        return label;
      }
      final settings=audioBypass?const TimelineAudioSettings():c.audioSettings;
      final pre=settings.active?math.min(offset,15):0;
      final i=addInput(c,offset-pre,count+pre),allSamples=(count+pre)*timelineSamplesPerFrame;
      final chain=<String>['[${i}:a:0]aresample=48000','aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo',
        'asetpts=PTS-STARTPTS','apad','atrim=end_sample=$allSamples','asetpts=N/SR/TB',
        ...settings.filters(allSamples),
        'apad','atrim=start_sample=${pre*timelineSamplesPerFrame}:end_sample=$allSamples',
        'asetpts=N/SR/TB','volume=${c.gain.toStringAsFixed(5)}'];
      filters.add('${chain.join(',')}[$label]');
      return label;
    }
    for(final p in project.placements(TimelineTrack.video)){
      final a=math.max(p.start,window.start),b=math.min(p.end,window.end);
      if(b<=a)continue;
      spans.add((start:a,end:b,label:clipAudio(p.clip,a-p.start,b-a)));
    }
    var merged=spans.first.label;
    for(var i=1;i<spans.length;i++){
      final previous=spans[i-1],current=spans[i],overlap=previous.end-current.start,next='audiojoin$i';
      if(overlap==0){filters.add('[$merged][${current.label}]concat=n=2:v=0:a=1,asetpts=N/SR/TB[$next]');}
      else{filters.add('[$merged][${current.label}]acrossfade=nb_samples=${overlap*timelineSamplesPerFrame}:c1=tri:c2=tri[$next]');}
      merged=next;
    }
    final crop=start-window.start,endCrop=crop+frames,samples=frames*timelineSamplesPerFrame;
    filters.add('[$merged]apad,atrim=start_sample=${crop*timelineSamplesPerFrame}:end_sample=${endCrop*timelineSamplesPerFrame},asetpts=N/SR/TB[basea]');
    final mix=<String>['basea'];
    for(final track in [TimelineTrack.audio1,TimelineTrack.audio2]){
      for(final p in project.placements(track)){
        final a=math.max(p.start,start),b=math.min(p.end,start+frames);
        if(b<=a)continue;
        final label=clipAudio(p.clip,a-p.start,b-a),timed='delay${serial++}';
        filters.add('[$label]adelay=${(a-start)*timelineSamplesPerFrame}S:all=1[$timed]');
        mix.add(timed);
      }
    }
    final gain=audioBypass?1.0:audioAmplitude(project.master.gainDb);
    filters.add('${mix.map((x)=>'[$x]').join()}amix=inputs=${mix.length}:duration=first:normalize=0:dropout_transition=0,'
      'volume=${gain.toStringAsFixed(6)},apad,atrim=end_sample=$samples,asetpts=N/SR/TB[mixraw]');
    return 'mixraw';
  }
  List<String> loudnessAnalysisArguments(){
    validate();
    if(!needsLoudnessAnalysis)throw const FormatException('Only full normalized output needs analysis');
    final args=<String>['-hide_banner','-loglevel','info','-filter_complex_threads','1'],filters=<String>[];
    var index=0;
    int add(TimelineClip clip,int offset,int count){
      final i=index++;
      args.addAll(['-threads','1','-ss',timelineSeconds(clip.inFrame+offset),'-t',timelineSeconds(count+2),...MediaIntakePolicy.inputOptions,'-i',clip.file]);
      return i;
    }
    final mix=_buildAudioGraph(filters,add);
    filters.add('[$mix]${project.master.loudnessExpression(analysis:true)}[measure]');
    return [...args,'-filter_complex',filters.join(';'),'-map','[measure]','-vn','-sn','-dn','-f','null','-'];
  }
  List<String> arguments(String output,{Map<String,String> titleImages=const {},Map<String,String> proxies=const {},TimelineLoudnessMeasurement? measurement,int encoderThreads=2}){
    validate();
    if(encoderThreads<1||encoderThreads>2)throw const FormatException('Invalid thread budget');
    if(needsLoudnessAnalysis&&measurement==null)throw const FormatException('يجب قياس المزيج الكامل قبل التصدير.');
    if(measurement!=null){if(!needsLoudnessAnalysis)throw const FormatException('Unexpected loudness measurement');measurement.validate();}
    if((!preview&&proxies.isNotEmpty)||proxies.keys.any((key)=>!proxyRequests.any((r)=>r.key==key))||
      proxies.values.any((path)=>path.isEmpty||project.clips.any((c)=>c.file==path)))throw const FormatException('Preview proxy mapping is not valid');
    if(output.isEmpty||project.clips.any((c)=>c.file==output)||titleImages.values.contains(output)||proxies.values.contains(output)||
      visibleTitles.any((t)=>titleImages[t.id]?.isNotEmpty!=true))throw const FormatException('مسار إخراج غير آمن.');
    final w=canvas.width,h=canvas.height;
    final args=<String>['-y','-filter_complex_threads','1'];
    final filters=<String>[],videoLabels=<String>[];
    final originalInputs=<String,int>{};
    final spans=<({int start,int end,TimelineClip clip})>[];
    var input=0,serial=0;
    int addInput(TimelineClip c,int offset,int count){
      final key=jsonEncode([c.id,offset,count]);
      final old=originalInputs[key];if(old!=null)return old;
      final i=input++;
      args.addAll(['-threads','1','-ss',timelineSeconds(c.inFrame+offset),'-t',timelineSeconds(count+2),...MediaIntakePolicy.inputOptions,'-i',c.file]);
      originalInputs[key]=i;return i;
    }
    int addVisual(TimelineClip c,int offset,int count){
      final path=preview?proxies[_request(c,offset,count).key]:null;
      if(path==null)return addInput(c,offset,count);
      final i=input++;
      args.addAll(['-threads','1',...MediaIntakePolicy.inputOptions,'-i',path]);
      return i;
    }
    // A preview beginning/ending inside a transition must render the whole
    // overlapping boundary first, then slice. This preserves fade phase.
    final main=project.placements(TimelineTrack.video),window=baseWindow;
    final windowStart=window.start,windowEnd=window.end;
    String effect(TimelineClip c)=>c.effect!=null&&c.effectStrength>0?',${c.effect!.expression(c.effectStrength)}':'';
    for(final p in main){
      final a=math.max(p.start,windowStart),b=math.min(p.end,windowEnd);
      if(b<=a)continue;
      final n=b-a,i=addVisual(p.clip,a-p.start,b-a),s=serial++;
      final v='v$s';
      filters.add('[${i}:v:0]setpts=PTS-STARTPTS,fps=30:start_time=0,'
        'scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=$w:$h:(ow-iw)/2:(oh-ih)/2,'
        'setsar=1${effect(p.clip)},format=yuv420p,tpad=stop_mode=clone:stop_duration=${timelineSeconds(n)},trim=end_frame=$n,settb=1/30,setpts=N,fps=30[$v]');
      videoLabels.add(v);spans.add((start:a,end:b,clip:p.clip));
    }
    var mergedV=videoLabels.first;
    for(var i=1;i<spans.length;i++){
      final previous=spans[i-1],current=spans[i],overlap=previous.end-current.start;
      final v='joinedv$i';
      if(overlap==0){
        filters.add('[$mergedV][${videoLabels[i]}]concat=n=2:v=1:a=0[cv$i]');
        filters.add('[cv$i]fps=30,format=yuv420p,settb=1/30,setpts=N,fps=30[$v]');
      }else{
        filters.add('[$mergedV][${videoLabels[i]}]xfade=transition=${current.clip.transition.native}:duration=${timelineSeconds(overlap)}:offset=${timelineSeconds(current.start-windowStart)}[xv$i]');
        filters.add('[xv$i]fps=30,format=yuv420p,settb=1/30,setpts=N,fps=30[$v]');
      }
      mergedV=v;
    }
    final crop=start-windowStart,endCrop=crop+frames;
    filters.add('[$mergedV]tpad=stop_mode=clone:stop_duration=0.2,trim=start_frame=$crop:end_frame=$endCrop,settb=1/30,setpts=N,fps=30[basev]');
    var lastVideo='basev';
    String linear(double a,double b,String clock)=>'(${a.toStringAsFixed(5)}+${(b-a).toStringAsFixed(5)}*$clock)';
    // Dynamic scale is evaluated on local clip time, position on the project
    // clock; both retain the same phase in a sliced preview.
    void animatedLayer({required int i,required int offset,required int elapsed,required int count,required int length,
      required TimelineMotion motion,required double opacity,required String prefix,required String extra}){
      final s=serial++,ov='ov$s',out='vo$s';
      final local='clip((t+${timelineSeconds(elapsed)})/${timelineSeconds(length)},0,1)';
      final global='clip((t+${timelineSeconds(elapsed-offset)})/${timelineSeconds(length)},0,1)';
      final size=linear(motion.from.size,motion.to.size,local);
      final x=linear(motion.from.x,motion.to.x,global),y=linear(motion.from.y,motion.to.y,global);
      final sw="max(2,trunc($w*$size/2)*2)",sh="max(2,trunc($h*$size/2)*2)";
      filters.add("[${i}:v:0]$prefix$extra,format=rgba,colorchannelmixer=aa=${opacity.toStringAsFixed(4)},"
        "scale=w='$sw':h='$sh':force_original_aspect_ratio=decrease:force_divisible_by=2:eval=frame,setsar=1,format=yuva420p,"
        "trim=end_frame=$count,setpts=N/(30*TB)+${timelineSeconds(offset)}/TB[$ov]");
      filters.add("[$lastVideo][$ov]overlay=x='(W-w)*$x':y='(H-h)*$y':eval=frame:eof_action=pass:repeatlast=0:"
        "enable='gte(t,${timelineSeconds(offset)})*lt(t,${timelineSeconds(offset+count)})'[$out]");
      lastVideo=out;
    }
    for(final p in project.placements(TimelineTrack.overlay)){
      final a=math.max(p.start,start),b=math.min(p.end,start+frames);
      if(b<=a)continue;
      final count=b-a,offset=a-start,i=addVisual(p.clip,a-p.start,b-a);
      if(p.clip.motion!=null){
        animatedLayer(i:i,offset:offset,elapsed:a-p.start,count:count,length:p.clip.length,motion:p.clip.motion!,opacity:1,
          prefix:'setpts=PTS-STARTPTS,fps=30:start_time=0,tpad=stop_mode=clone:stop_duration=${timelineSeconds(count)}',extra:effect(p.clip));
        continue;
      }
      final s=serial++,ov='ov$s',out='vo$s';
      final ow=math.max(36,w~/6*2),oh=math.max(36,h~/6*2),margin=math.max(4,math.min(w,h)~/40);
      final left=p.clip.corner==TimelineCorner.topLeft||p.clip.corner==TimelineCorner.bottomLeft;
      final top=p.clip.corner==TimelineCorner.topLeft||p.clip.corner==TimelineCorner.topRight;
      final x=left?'$margin':'main_w-overlay_w-$margin',y=top?'$margin':'main_h-overlay_h-$margin';
      filters.add('[${i}:v:0]setpts=PTS-STARTPTS,fps=30:start_time=0,scale=$ow:$oh:force_original_aspect_ratio=decrease:force_divisible_by=2,'
        'setsar=1${effect(p.clip)},format=yuv420p,tpad=stop_mode=clone:stop_duration=${timelineSeconds(count)},trim=end_frame=$count,'
        'setpts=N/(30*TB)+${timelineSeconds(offset)}/TB[$ov]');
      filters.add('[$lastVideo][$ov]overlay=x=$x:y=$y:eof_action=pass:repeatlast=0:enable=\'gte(t,${timelineSeconds(offset)})*lt(t,${timelineSeconds(offset+count)})\'[$out]');
      lastVideo=out;
    }
    for(final title in visibleTitles){
      final a=math.max(title.startFrame,start),b=math.min(title.endFrame,start+frames),count=b-a;
      final i=input++;
      args.addAll(['-threads','1','-loop','1','-framerate','30','-t',timelineSeconds(count+1),...MediaIntakePolicy.inputOptions,'-i',titleImages[title.id]!]);
      animatedLayer(i:i,offset:a-start,elapsed:a-title.startFrame,count:count,length:title.length,motion:title.motion,
        opacity:title.opacity,prefix:'setpts=PTS-STARTPTS,fps=30:start_time=0',extra:'');
    }
    final mix=_buildAudioGraph(filters,addInput),samples=frames*timelineSamplesPerFrame;
    final normalize=!audioBypass&&project.master.target!=TimelineLoudnessTarget.off&&
      measurement?.unmeasurable!=true&&frames>=12;
    final chain=<String>['[$mix]anull',
      if(normalize)...[project.master.loudnessExpression(measured:measurement),'aresample=48000','aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo'],
      'alimiter=limit=${normalize?audioAmplitude(TimelineAudioMaster.targetPeak).toStringAsFixed(6):'0.95'}:level=0:latency=1',
      'apad','atrim=end_sample=$samples','asetpts=N/SR/TB'];
    filters.add('${chain.join(',')}[outa]');
    args.addAll(['-filter_complex',filters.join(';'),'-map','[$lastVideo]','-map','[outa]',
      ...H264EncoderPolicy.arguments(crf:preview?28:23,maxEdge:w>h?w:h,fps:30),'-threads','$encoderThreads','-pix_fmt','yuv420p',
      '-c:a','aac','-ar','48000','-b:a','160k','-t',timelineSeconds(frames),'-movflags','+faststart',output]);
    return args;
  }
}
