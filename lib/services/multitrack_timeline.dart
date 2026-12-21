import 'dart:math' as math;
import 'layer_render_plan.dart';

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

class TimelineClip {
  const TimelineClip({required this.id,required this.file,required this.label,required this.track,
    required this.sourceFrames,required this.inFrame,required this.outFrame,required this.hasAudio,
    this.startFrame=0,this.gain=1,this.corner=TimelineCorner.bottomRight});
  final String id,file,label;
  final TimelineTrack track;
  final int sourceFrames,inFrame,outFrame,startFrame;
  final bool hasAudio;
  final double gain;
  final TimelineCorner corner;
  int get length=>outFrame-inFrame;
  int get endFrame=>startFrame+length;
  TimelineClip withValues({String? id,int? inFrame,int? outFrame,int? startFrame,double? gain,TimelineCorner? corner})=>
    TimelineClip(id:id??this.id,file:file,label:label,track:track,sourceFrames:sourceFrames,
      inFrame:inFrame??this.inFrame,outFrame:outFrame??this.outFrame,hasAudio:hasAudio,
      startFrame:startFrame??this.startFrame,gain:gain??this.gain,corner:corner??this.corner);
  void validate(){
    if(id.isEmpty||id.length>128||file.isEmpty||file.length>4096||label.isEmpty||label.length>512||
      sourceFrames<timelineMinFrames||inFrame<0||outFrame>sourceFrames||length<timelineMinFrames||
      startFrame<0||gain<0||gain>2||!gain.isFinite||
      (track==TimelineTrack.video&&startFrame!=0)||
      ((track==TimelineTrack.audio1||track==TimelineTrack.audio2)&&!hasAudio)){
      throw const FormatException('بيانات المقطع غير صالحة.');
    }
  }
  Map<String,dynamic> toJson()=>{'id':id,'file':file,'label':label,'track':track.name,'sourceFrames':sourceFrames,
    'inFrame':inFrame,'outFrame':outFrame,'startFrame':startFrame,'hasAudio':hasAudio,'gain':gain,'corner':corner.name};
  factory TimelineClip.fromJson(Map<String,dynamic> j){
    final c=TimelineClip(id:j['id'] as String,file:j['file'] as String,label:j['label'] as String,
      track:TimelineTrack.values.byName(j['track'] as String),sourceFrames:j['sourceFrames'] as int,
      inFrame:j['inFrame'] as int,outFrame:j['outFrame'] as int,startFrame:j['startFrame'] as int,
      hasAudio:j['hasAudio'] as bool,gain:(j['gain'] as num).toDouble(),corner:TimelineCorner.values.byName(j['corner'] as String));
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
  TimelineProject({required List<TimelineClip> clips,this.aspect=TimelineAspect.original}):clips=List.unmodifiable(clips){validate();}
  final List<TimelineClip> clips;
  final TimelineAspect aspect;
  List<TimelineClip> lane(TimelineTrack t)=>clips.where((c)=>c.track==t).toList();
  int get duration=>lane(TimelineTrack.video).fold(0,(a,c)=>a+c.length);
  TimelineClip clip(String id)=>clips.firstWhere((c)=>c.id==id);
  List<TimelinePlacement> placements(TimelineTrack t){
    final list=lane(t);
    if(t!=TimelineTrack.video){list.sort((a,b)=>a.startFrame.compareTo(b.startFrame));return list.map((c)=>TimelinePlacement(c,c.startFrame)).toList();}
    var offset=0;
    return [for(final c in list)TimelinePlacement(c,(offset+=c.length)-c.length)];
  }
  TimelinePlacement placement(String id)=>placements(clip(id).track).firstWhere((p)=>p.clip.id==id);
  void validate(){
    if(clips.isEmpty||clips.length>12||lane(TimelineTrack.video).isEmpty||lane(TimelineTrack.video).length>6||
      duration>timelineMaxFrames||clips.map((c)=>c.id).toSet().length!=clips.length)throw const FormatException('حتى 12 مقطعًا و6 مقاطع فيديو و10 دقائق لكل مشروع.');
    for(final c in clips){c.validate();}
    for(final t in TimelineTrack.values.where((t)=>t!=TimelineTrack.video)){
      var end=0;
      for(final pos in placements(t)){
        if(pos.start<end||pos.end>duration)throw const FormatException('المقطع يتداخل مع مقطع في المسار نفسه أو يتجاوز نهاية الفيديو.');
        end=pos.end;
      }
    }
  }
  TimelineProject withAspect(TimelineAspect value)=>TimelineProject(clips:clips,aspect:value);
  TimelineProject add(TimelineClip value)=>TimelineProject(clips:[...clips,value],aspect:aspect);
  TimelineProject replace(TimelineClip value){
    clip(value.id);
    return TimelineProject(clips:[for(final c in clips)c.id==value.id?value:c],aspect:aspect);
  }
  TimelineProject remove(String id){
    clip(id);return TimelineProject(clips:clips.where((c)=>c.id!=id).toList(),aspect:aspect);
  }
  TimelineProject split(String id,int playhead,String newId){
    final pos=placement(id),c=pos.clip;
    final delta=playhead-pos.start;
    if(delta<timelineMinFrames||delta>c.length-timelineMinFrames)throw const FormatException('ضع مؤشر التشغيل داخل المقطع واترك 0.2 ثانية على كل جانب.');
    final source=c.inFrame+delta;
    return TimelineProject(aspect:aspect,clips:[for(final item in clips)
      if(item.id==id)...[c.withValues(outFrame:source),c.withValues(id:newId,inFrame:source,
        startFrame:c.track==TimelineTrack.video?0:playhead)]else item]);
  }
  TimelineProject reorderVideo(String id,int index){
    final c=clip(id);
    if(c.track!=TimelineTrack.video)throw const FormatException('ليس مقطع فيديو رئيسيًا.');
    final main=lane(TimelineTrack.video)..removeWhere((v)=>v.id==id);
    main.insert(index.clamp(0,main.length).toInt(),c);
    return TimelineProject(clips:[...main,...clips.where((v)=>v.track!=TimelineTrack.video)],aspect:aspect);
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
  Map<String,dynamic> toJson()=>{'version':1,'aspect':aspect.name,'clips':clips.map((c)=>c.toJson()).toList()};
  factory TimelineProject.fromJson(Map<String,dynamic> j){
    if(j['version']!=1)throw const FormatException('إصدار مشروع غير مدعوم.');
    final list=j['clips'] as List;
    if(list.length>12)throw const FormatException('Too many clips');
    return TimelineProject(clips:list.map((c)=>TimelineClip.fromJson(c as Map<String,dynamic>)).toList(),
      aspect:TimelineAspect.values.byName(j['aspect'] as String));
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

/// All intervals, including preview slices, are in output frames. Every
/// video segment is normalized to 30 fps and each audio interval to 48 kHz.
class TimelineRenderPlan {
  TimelineRenderPlan({required this.project,required this.originalCanvas,this.previewStart});
  final TimelineProject project;
  final LayerCanvas originalCanvas;
  final int? previewStart;
  bool get preview=>previewStart!=null;
  int get start=>previewStart??0;
  int get frames=>preview?math.min(6*timelineFps,project.duration-start):project.duration;
  int get durationMs=>timelineMs(frames);
  LayerCanvas get canvas{
    final full=switch(project.aspect){
      TimelineAspect.original=>originalCanvas,TimelineAspect.landscape=>const LayerCanvas(1280,720),
      TimelineAspect.portrait=>const LayerCanvas(720,1280),TimelineAspect.square=>const LayerCanvas(960,960)};
    return preview?full.half():full;
  }
  void validate(){
    project.validate();
    if(start<0||frames<timelineMinFrames||start+frames>project.duration||
      canvas.width<72||canvas.height<72||canvas.width>1280||canvas.height>1280||canvas.width.isOdd||canvas.height.isOdd){
      throw const FormatException('نطاق معاينة أو أبعاد غير صالحة.');
    }
  }
  List<String> arguments(String output){
    validate();
    if(output.isEmpty||project.clips.any((c)=>c.file==output))throw const FormatException('مسار إخراج غير آمن.');
    final w=canvas.width,h=canvas.height;
    final args=<String>['-y','-filter_complex_threads','1'];
    final filters=<String>[],videoLabels=<String>[],audioLabels=<String>[],mix=<String>['basea'];
    var input=0,serial=0;
    int addInput(TimelineClip c,int offset,int count){
      final i=input++;
      args.addAll(['-threads','1','-ss',timelineSeconds(c.inFrame+offset),'-t',timelineSeconds(count+2),'-i',c.file]);
      return i;
    }
    String normalizedAudio(int i,int count,double gain){
      final samples=count*timelineSamplesPerFrame;
      return '[${i}:a:0]aresample=48000,aformat=sample_fmts=fltp:sample_rates=48000:channel_layouts=stereo,'
        'asetpts=PTS-STARTPTS,apad,atrim=end_sample=$samples,asetpts=N/SR/TB,volume=${gain.toStringAsFixed(5)}';
    }
    // Base video must cover the interval without gaps.
    for(final p in project.placements(TimelineTrack.video)){
      final a=math.max(p.start,start),b=math.min(p.end,start+frames);
      if(b<=a)continue;
      final n=b-a,i=addInput(p.clip,a-p.start,n),s=serial++;
      final v='v$s',au='a$s';
      filters.add('[${i}:v:0]setpts=PTS-STARTPTS,fps=30:start_time=0,'
        'scale=$w:$h:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=$w:$h:(ow-iw)/2:(oh-ih)/2,'
        'setsar=1,format=yuv420p,tpad=stop_mode=clone:stop_duration=${timelineSeconds(n)},trim=end_frame=$n,setpts=N/(30*TB)[$v]');
      if(p.clip.hasAudio){filters.add('${normalizedAudio(i,n,p.clip.gain)}[$au]');}
      else{filters.add('anullsrc=r=48000:cl=stereo,atrim=end_sample=${n*timelineSamplesPerFrame},'
          'aformat=sample_fmts=fltp,asetpts=N/SR/TB[$au]');}
      videoLabels.add(v);audioLabels.add(au);
    }
    final pairs=[for(var i=0;i<videoLabels.length;i++) '[${videoLabels[i]}][${audioLabels[i]}]'].join();
    filters.add('${pairs}concat=n=${videoLabels.length}:v=1:a=1[basev][basea]');
    var lastVideo='basev';
    for(final p in project.placements(TimelineTrack.overlay)){
      final a=math.max(p.start,start),b=math.min(p.end,start+frames);
      if(b<=a)continue;
      final count=b-a,offset=a-start,i=addInput(p.clip,a-p.start,count),s=serial++;
      final ov='ov$s',out='vo$s';
      final ow=math.max(36,w~/6*2),oh=math.max(36,h~/6*2),margin=math.max(4,math.min(w,h)~/40);
      final left=p.clip.corner==TimelineCorner.topLeft||p.clip.corner==TimelineCorner.bottomLeft;
      final top=p.clip.corner==TimelineCorner.topLeft||p.clip.corner==TimelineCorner.topRight;
      final x=left?'$margin':'main_w-overlay_w-$margin',y=top?'$margin':'main_h-overlay_h-$margin';
      filters.add('[${i}:v:0]setpts=PTS-STARTPTS,fps=30:start_time=0,scale=$ow:$oh:force_original_aspect_ratio=decrease:force_divisible_by=2,'
        'setsar=1,format=yuv420p,tpad=stop_mode=clone:stop_duration=${timelineSeconds(count)},trim=end_frame=$count,'
        'setpts=N/(30*TB)+${timelineSeconds(offset)}/TB[$ov]');
      filters.add('[$lastVideo][$ov]overlay=x=$x:y=$y:eof_action=pass:repeatlast=0:enable=\'gte(t,${timelineSeconds(offset)})*lt(t,${timelineSeconds(offset+count)})\'[$out]');
      lastVideo=out;
    }
    for(final track in [TimelineTrack.audio1,TimelineTrack.audio2]){
      for(final p in project.placements(track)){
        final a=math.max(p.start,start),b=math.min(p.end,start+frames);
        if(b<=a)continue;
        final n=b-a,i=addInput(p.clip,a-p.start,n),s=serial++,label='mix$s';
        filters.add('${normalizedAudio(i,n,p.clip.gain)},adelay=${(a-start)*timelineSamplesPerFrame}S:all=1[$label]');
        mix.add(label);
      }
    }
    final samples=frames*timelineSamplesPerFrame;
    filters.add('${mix.map((x)=>'[$x]').join()}amix=inputs=${mix.length}:duration=first:normalize=0:dropout_transition=0,'
      'alimiter=limit=0.95:level=0:latency=1,apad,atrim=end_sample=$samples,asetpts=N/SR/TB[outa]');
    args.addAll(['-filter_complex',filters.join(';'),'-map','[$lastVideo]','-map','[outa]',
      '-c:v','libx264','-preset','veryfast','-crf',preview?'28':'23','-threads','2','-pix_fmt','yuv420p',
      '-c:a','aac','-ar','48000','-b:a','160k','-t',timelineSeconds(frames),'-movflags','+faststart',output]);
    return args;
  }
}
