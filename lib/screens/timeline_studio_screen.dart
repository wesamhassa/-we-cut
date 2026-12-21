import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import '../services/layer_render_plan.dart';
import '../services/effects_plan.dart';
import '../services/effects_render_service.dart';
import '../services/person_mask_bridge.dart';
import '../services/render_performance_policy.dart';
import '../services/timeline_preview_cache.dart';
import '../services/timeline_audio_processing.dart';
import '../services/waveform_service.dart';
import '../services/media_import_service.dart';
import '../services/multitrack_timeline.dart';
import '../services/pro_export_service.dart';
import '../services/studio_draft_store.dart';
import '../services/timeline_project_package.dart';
import 'draft_render_studio_state.dart';
import 'time_range_dialog.dart';

class TimelineStudioScreen extends StatefulWidget{
  const TimelineStudioScreen({super.key,required this.source});
  final File source;
  @override
  State<TimelineStudioScreen> createState()=>_TimelineStudioState();
}

class _TimelineStudioState extends DraftRenderStudioState<TimelineStudioScreen>{
  TimelineHistory? _history;
  LayerCanvas? _canvas;
  bool _loading=true,_picking=false,_snap=true;
  int _playhead=0,_zoom=1;
  String? _selected,_dragId;
  double _dragDx=0;
  double? _pendingGain;
  String? _gainId;
  bool _waveBusy=false,_showWaves=false;
  TimelinePreviewMode _previewMode=TimelinePreviewMode.automatic;
  String _previewInfo='';
  String _projectName='مشروع فيديو';
  final _waves=<String,List<double>>{};
  bool get locked=>busy||_loading||_picking||_waveBusy;
  TimelineProject get project=>_history!.current;
  TimelineClip? get selected{
    if(_history==null||_selected==null)return null;
    for(final c in project.clips){if(c.id==_selected)return c;}
    return null;
  }
  TimelineTitle? get selectedTitle{
    if(_history==null||_selected==null)return null;
    for(final t in project.titles){if(t.id==_selected)return t;}return null;
  }
  String _id()=>DateTime.now().microsecondsSinceEpoch.toString();
  String _time(int frame){
    final ms=timelineMs(frame),d=Duration(milliseconds:ms);
    return '${d.inMinutes.toString().padLeft(2,'0')}:${(d.inSeconds%60).toString().padLeft(2,'0')}.${(ms%1000).toString().padLeft(3,'0')}';
  }
  String _track(TimelineTrack t)=>switch(t){
    TimelineTrack.video=>'فيديو',TimelineTrack.overlay=>'PIP',TimelineTrack.audio1=>'صوت 1',TimelineTrack.audio2=>'صوت 2'};
  Color _color(TimelineTrack t)=>switch(t){
    TimelineTrack.video=>const Color(0xff2563a6),TimelineTrack.overlay=>const Color(0xff7854ab),
    TimelineTrack.audio1=>const Color(0xff167d70),TimelineTrack.audio2=>const Color(0xffa56b1a)};
  IconData _icon(TimelineTrack t)=>switch(t){
    TimelineTrack.video=>Icons.movie_outlined,TimelineTrack.overlay=>Icons.picture_in_picture_alt,
    _=>Icons.audiotrack};
  String _aspect(TimelineAspect a)=>switch(a){
    TimelineAspect.original=>'الأصلي',TimelineAspect.landscape=>'16:9',TimelineAspect.portrait=>'9:16',TimelineAspect.square=>'1:1'};
  String _corner(TimelineCorner c)=>switch(c){
    TimelineCorner.topLeft=>'أعلى يسار',TimelineCorner.topRight=>'أعلى يمين',
    TimelineCorner.bottomLeft=>'أسفل يسار',TimelineCorner.bottomRight=>'أسفل يمين'};
  @override
  void initState(){super.initState();unawaited(_initialize());}
  Future<void> _initialize()async{
    final player=VideoPlayerController.file(widget.source);
    try{
      final probe=await ProExportMedia.probe(widget.source);
      final sourceFrames=probe.durationMs*timelineFps~/1000;
      if(!probe.hasVideo||sourceFrames<timelineMinFrames)throw Exception('الفيديو غير صالح.');
      await player.initialize();
      final size=player.value.size;
      final maxEdge=math.max(size.width,size.height).round().clamp(144,1280).toInt();
      if(!mounted)return;
      setState((){
        _canvas=LayerCanvas.fromAspect(player.value.aspectRatio,maxEdge:maxEdge~/2*2);
        _history=TimelineHistory(TimelineProject(clips:[TimelineClip(id:_id(),file:widget.source.path,label:p.basename(widget.source.path),
          track:TimelineTrack.video,sourceFrames:sourceFrames,inFrame:0,outFrame:math.min(sourceFrames,timelineMaxFrames),hasAudio:probe.hasAudio)]));
        _selected=project.clips.first.id;
        final base=p.basenameWithoutExtension(widget.source.path);
        _projectName=base.isEmpty?'مشروع فيديو':base.length>80?base.substring(0,80):base;
        if(sourceFrames>timelineMaxFrames)message='بدأ المشروع بأول عشر دقائق؛ يمكنك تغيير نطاق المصدر بالقص.';
      });
      await initializeDraft();
    }catch(e){if(mounted)setState(()=>message='تعذر فتح الخط الزمني: $e');}
    finally{await player.dispose();if(mounted)setState(()=>_loading=false);}
  }
  @override
  StudioDraftKind get draftKind=>StudioDraftKind.timeline;
  @override
  File get draftSource=>widget.source;
  @override
  List<String> get draftAssets=>project.clips.map((c)=>c.file).toSet().toList();
  @override
  Map<String,dynamic> captureDraft()=>{'projectName':_projectName,'project':project.toJson(),'playhead':_playhead,'selected':_selected,'snap':_snap,'zoom':_zoom,'previewMode':_previewMode.name};
  @override
  void restoreDraft(Map<String,dynamic> data){
    final restored=TimelineProject.fromJson(data['project'] as Map<String,dynamic>);
    final cursor=draftInt(data['playhead'],0,restored.duration);
    final snap=data['snap'] as bool,zoom=draftInt(data['zoom'],1,8);
    if(![1,2,4,8].contains(zoom))throw const FormatException('Invalid zoom');
    final id=data['selected'] as String?;
    _previewMode=TimelinePreviewMode.values.byName((data['previewMode']??'automatic') as String);
    _projectName=data['projectName'] is String?TimelineProjectPackage.normalizeName(data['projectName'] as String):_projectName;
    _history=TimelineHistory(restored);_playhead=cursor;_snap=snap;_zoom=zoom;
    _selected=restored.clips.any((c)=>c.id==id)||restored.titles.any((t)=>t.id==id)?id:null;
  }
  void _sync(){
    _playhead=_playhead.clamp(0,project.duration).toInt();
    if(selected==null&&selectedTitle==null)_selected=project.clips.first.id;
  }
  void _edit(TimelineProject Function() edit,{String? select}){
    if(locked)return;
    try{
      final next=edit();
      setState((){
        _history!.push(next);
        if(select!=null)_selected=select;
        _sync();message='';_previewInfo='';
      });
    }catch(e){if(mounted)setState(()=>message=e.toString());}
  }
  void _undo(bool redo){
    if(locked)return;
    setState((){
      if(redo){_history!.redo();}else{_history!.undo();}
      _sync();message='';
    });
  }
  Future<void> _import(TimelineTrack track)async{
    if(locked||project.clips.length>=12)return;
    final audio=track==TimelineTrack.audio1||track==TimelineTrack.audio2;
    File? imported;
    var accepted=false;
    setState(()=>_picking=true);
    try{
      final result=await FilePicker.platform.pickFiles(type:audio?FileType.audio:FileType.video);
      if(result==null||!mounted)return;
      final picked=result.files.single;
      imported=await MediaImportService.importPickedFile(pickedFile:picked,subFolder:'timeline_media',prefix:'timeline',
        fallbackExtension:audio?'m4a':'mp4');
      final probe=await ProExportMedia.probe(imported);
      final sourceFrames=probe.durationMs*timelineFps~/1000;
      if((audio?!probe.hasAudio:!probe.hasVideo)||sourceFrames<timelineMinFrames)throw Exception('الملف لا يحتوي المسار المطلوب.');
      if(!mounted)return;
      final start=track==TimelineTrack.video?0:_playhead;
      final remaining=track==TimelineTrack.video?timelineMaxFrames-project.duration:project.duration-start;
      // Fit to the remaining empty interval, never silently replace another clip.
      var available=remaining;
      if(track!=TimelineTrack.video){
        for(final pos in project.placements(track)){
          if(pos.start<=start&&start<pos.end)throw Exception('المؤشر داخل مقطع موجود؛ اختر مساحة فارغة.');
          if(pos.start>start)available=math.min(available,pos.start-start);
        }
      }
      final n=math.min(sourceFrames,available);
      if(n<timelineMinFrames)throw Exception('لا توجد مساحة كافية في المسار.');
      final clip=TimelineClip(id:_id(),file:imported.path,label:picked.name,track:track,sourceFrames:sourceFrames,
        inFrame:0,outFrame:n,startFrame:start,hasAudio:probe.hasAudio);
      final next=project.add(clip);
      setState((){
        _history!.push(next);_selected=clip.id;_sync();
        message=n<sourceFrames?'أضيف المقطع ضمن المساحة المتاحة؛ يمكنك تعديل نطاقه.':'';
      });
      accepted=true;
    }catch(e){if(mounted)setState(()=>message='تعذر إضافة المقطع: $e');}
    finally{
      if(!accepted&&imported!=null){try{await imported.delete();}catch(_){}}
      if(mounted)setState(()=>_picking=false);
    }
  }
  Future<void> _trim(TimelineClip clip)async{
    if(locked)return;
    final range=await editTimeRange(context,RangeValues(timelineMs(clip.inFrame).toDouble(),timelineMs(clip.outFrame).toDouble()),
      timelineMs(clip.sourceFrames).toDouble());
    if(!mounted||range==null)return;
    _edit(()=>project.replace(clip.withValues(inFrame:timelineFrames(range.start.round()),outFrame:timelineFrames(range.end.round()))));
  }
  Future<void> _setStart(TimelineClip clip)async{
    if(locked)return;
    var value=_time(clip.startFrame),error='';
    final start=await showDialog<int>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('موضع المقطع على الخط الزمني'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextFormField(initialValue:value,textDirection:TextDirection.ltr,decoration:const InputDecoration(labelText:'دقائق:ثوانٍ.أجزاء'),
          onChanged:(v)=>value=v),
        if(error.isNotEmpty)Text(error),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),FilledButton(onPressed:(){
        var normalized=value.trim();
        for(var i=0;i<10;i++){normalized=normalized.replaceAll('٠١٢٣٤٥٦٧٨٩'[i],'$i').replaceAll('۰۱۲۳۴۵۶۷۸۹'[i],'$i');}
        final parts=normalized.split(':');
        final m=parts.length==2?int.tryParse(parts[0]):null,s=parts.length==2?double.tryParse(parts[1]):null;
        if(m==null||s==null||m<0||m>10||!s.isFinite||s<0||s>=60){refresh(()=>error='توقيت غير صالح');return;}
        final frame=timelineFrames(((m*60+s)*1000).round());
        if(frame+clip.length>project.duration){refresh(()=>error='يتجاوز المقطع مدة الفيديو');return;}
        Navigator.pop(ctx,frame);
      },child:const Text('تطبيق'))])));
    if(mounted&&start!=null)_edit(()=>project.moveTimed(clip.id,start,playhead:_playhead,snap:false));
  }
  void _cursor(int frame){
    if(locked)return;
    setState(()=>_playhead=frame.clamp(0,project.duration).toInt());
  }
  void _finishDrag(TimelinePlacement placement,double pxPerFrame){
    if(_dragId!=placement.clip.id)return;
    final dx=_dragDx;
    setState((){_dragId=null;_dragDx=0;});
    if(dx.abs()<2)return;
    final delta=(dx/pxPerFrame).round(),c=placement.clip;
    if(c.track==TimelineTrack.video){
      final center=(placement.start+placement.end)/2+delta;
      final index=project.placements(TimelineTrack.video).where((p)=>p.clip.id!=c.id&&(p.start+p.end)/2<center).length;
      _edit(()=>project.reorderVideo(c.id,index),select:c.id);
    }else{_edit(()=>project.moveTimed(c.id,placement.start+delta,playhead:_playhead,snap:_snap),select:c.id);}
  }
  String _waveKey(TimelineClip c)=>'${c.file}\n${c.inFrame}:${c.outFrame}';
  Future<void> _loadWaves()async{
    if(locked)return;
    final clips=project.clips.where((c)=>c.hasAudio&&c.track!=TimelineTrack.overlay).toList();
    setState((){_showWaves=true;_waveBusy=true;message='';});
    var failed=0;
    try{
      for(final c in clips){
        if(!mounted)return;
        final key=_waveKey(c);
        if(_waves.containsKey(key))continue;
        try{
          final samples=await WaveformService.extractRange(c.file,Duration(milliseconds:timelineMs(c.inFrame)),
            Duration(milliseconds:timelineMs(c.outFrame)-timelineMs(c.inFrame)));
          if(!mounted)return;
          setState((){
            if(_waves.length>=32)_waves.remove(_waves.keys.first);
            _waves[key]=samples;
          });
        }catch(_){failed++;}
      }
    }finally{
      if(mounted)setState((){_waveBusy=false;if(failed>0)message='تعذر قراءة الموجة في $failed مقطع؛ يمكن المحاولة مرة أخرى.';});
    }
  }
  Future<void> _effect(TimelineClip clip)async{
    var kind=clip.effect?.name??'none',strength=clip.effectStrength.toDouble();
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('مؤثر المقطع'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButton<String>(value:kind,isExpanded:true,items:[const DropdownMenuItem(value:'none',child:Text('بدون مؤثر')),
          for(final effect in VideoEffectKind.values)DropdownMenuItem(value:effect.name,child:Text(effect.label))],
          onChanged:(v){if(v!=null)refresh(()=>kind=v);}),
        Text('القوة ${strength.round()}%'),
        Slider(value:strength,max:100,divisions:20,onChanged:kind=='none'?null:(v)=>refresh(()=>strength=v)),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تطبيق'))])));
    if(mounted&&confirmed==true)_edit(()=>project.replace(clip.withValues(
      effect:kind=='none'?null:VideoEffectKind.values.byName(kind),clearEffect:kind=='none',effectStrength:strength.round())));
  }
  Future<void> _transition(TimelineClip clip)async{
    final main=project.lane(TimelineTrack.video),index=main.indexWhere((v)=>v.id==clip.id);
    if(index<1)return;
    final previous=main[index-1],outgoing=index+1<main.length?main[index+1].transitionFrames:0;
    final maxFrames=math.min(60,math.min(previous.length-previous.transitionFrames-1,clip.length-outgoing-1));
    var kind=clip.transition,frames=clip.transitionFrames==0?math.min(18,math.max(6,maxFrames)):clip.transitionFrames;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('انتقال من المقطع السابق'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButton<TransitionKind>(value:kind,isExpanded:true,
          items:[for(final k in TransitionKind.values)if(k==TransitionKind.cut||maxFrames>=6)DropdownMenuItem(value:k,child:Text(k.label))],
          onChanged:(v){if(v!=null)refresh(()=>kind=v);}),
        if(kind!=TransitionKind.cut)...[
          Text('مدة التداخل: ${timelineMs(frames)} مللي ثانية'),
          if(maxFrames>6)Slider(value:frames.toDouble(),min:6,max:maxFrames.toDouble(),divisions:maxFrames-6,onChanged:(v)=>refresh(()=>frames=v.round())),
          const Text('سيُخصم التداخل من مدة الفيديو، ويُرفض إذا تجاوزت المسارات الأخرى نهاية المشروع.'),
        ],
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تطبيق'))])));
    if(mounted&&confirmed==true)_edit(()=>project.replace(clip.withValues(transition:kind,transitionFrames:kind==TransitionKind.cut?0:frames)));
  }
  TimelineMotion _defaultMotion(TimelineClip clip){
    final left=clip.corner==TimelineCorner.topLeft||clip.corner==TimelineCorner.bottomLeft;
    final top=clip.corner==TimelineCorner.topLeft||clip.corner==TimelineCorner.topRight;
    final t=LayerTransform(left ? .03 : .97,top ? .03 : .97,.33);return TimelineMotion(t,t);
  }
  Future<TimelineMotion?> _motionDialog(TimelineMotion initial){
    var from=initial.from,to=initial.to;
    return showDialog<TimelineMotion>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
      Widget slider(String label,double value,double min,void Function(double) change)=>Row(children:[
        SizedBox(width:72,child:Text('$label ${(value*100).round()}%')),
        Expanded(child:Slider(value:value,min:min,max:1,divisions:20,onChanged:(v)=>refresh(()=>change(v)))),
      ]);
      return AlertDialog(title:const Text('إطارات الحركة المفتاحية'),scrollable:true,content:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('بداية المقطع'),
        slider('أفقي',from.x,0,(v)=>from=from.withValues(x:v)),
        slider('رأسي',from.y,0,(v)=>from=from.withValues(y:v)),
        slider('الحجم',from.size,.1,(v)=>from=from.withValues(size:v)),
        const Divider(),const Text('نهاية المقطع'),
        slider('أفقي',to.x,0,(v)=>to=to.withValues(x:v)),
        slider('رأسي',to.y,0,(v)=>to=to.withValues(y:v)),
        slider('الحجم',to.size,.1,(v)=>to=to.withValues(size:v)),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,TimelineMotion(from,to)),child:const Text('تطبيق'))]);
    }));
  }
  Future<void> _clipMotion(TimelineClip clip)async{
    final motion=await _motionDialog(clip.motion??_defaultMotion(clip));
    if(mounted&&motion!=null)_edit(()=>project.replace(clip.withValues(motion:motion)));
  }
  Future<String?> _titleText([String initial=''])async{
    var value=initial;
    return showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('نص العنوان'),
      content:TextFormField(initialValue:initial,autofocus:true,maxLength:240,maxLines:4,onChanged:(v)=>value=v,
        decoration:const InputDecoration(hintText:'اكتب النص')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:(){if(value.trim().isNotEmpty)Navigator.pop(ctx,value.trim());},child:const Text('حفظ'))]));
  }
  Future<void> _addTitle()async{
    final start=_playhead;
    var end=math.min(project.duration,start+90);
    for(final t in project.titles){
      if(t.startFrame<=start&&start<t.endFrame){setState(()=>message='اختر موضعًا فارغًا في مسار النص.');return;}
      if(t.startFrame>start)end=math.min(end,t.startFrame);
    }
    if(end-start<timelineMinFrames){setState(()=>message='لا توجد مساحة كافية للنص.');return;}
    final text=await _titleText();
    if(!mounted||text==null)return;
    final t=TimelineTitle(id:_id(),text:text,startFrame:start,endFrame:end);
    _edit(()=>project.addTitle(t),select:t.id);
  }
  Future<void> _editTitleText(TimelineTitle title)async{
    final text=await _titleText(title.text);
    if(mounted&&text!=null)_edit(()=>project.replaceTitle(title.withValues(text:text)));
  }
  Future<void> _titleRange(TimelineTitle title)async{
    final range=await editTimeRange(context,RangeValues(timelineMs(title.startFrame).toDouble(),timelineMs(title.endFrame).toDouble()),
      timelineMs(project.duration).toDouble());
    if(mounted&&range!=null)_edit(()=>project.replaceTitle(title.withValues(
      startFrame:timelineFrames(range.start.round()),endFrame:timelineFrames(range.end.round()))));
  }
  Future<void> _titleMotion(TimelineTitle title)async{
    final motion=await _motionDialog(title.motion);
    if(mounted&&motion!=null)_edit(()=>project.replaceTitle(title.withValues(motion:motion)));
  }
  Widget _titlePanel(TimelineTitle title)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(title.text,maxLines:3,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.titleMedium),
      Text('${_time(title.startFrame)} — ${_time(title.endFrame)}'),
      Wrap(spacing:6,runSpacing:4,children:[
        OutlinedButton.icon(onPressed:locked?null:()=>_editTitleText(title),icon:const Icon(Icons.edit),label:const Text('تعديل النص')),
        OutlinedButton.icon(onPressed:locked?null:()=>_titleRange(title),icon:const Icon(Icons.schedule),label:const Text('المدة والموضع')),
        OutlinedButton.icon(onPressed:locked?null:()=>_titleMotion(title),icon:const Icon(Icons.animation),label:const Text('الحركة')),
        OutlinedButton.icon(onPressed:locked?null:()=>_edit(()=>project.removeTitle(title.id)),icon:const Icon(Icons.delete_outline),label:const Text('حذف')),
        FilterChip(label:const Text('ذهبي'),selected:title.gold,onSelected:locked?null:(v)=>_edit(()=>project.replaceTitle(title.withValues(gold:v)))),
        FilterChip(label:const Text('خلفية'),selected:title.dark,onSelected:locked?null:(v)=>_edit(()=>project.replaceTitle(title.withValues(dark:v)))),
      ]),
      Row(children:[const Text('شفافية'),Expanded(child:Slider(value:title.opacity,min:0,max:1,divisions:10,
        onChanged:locked?null:(v)=>_edit(()=>project.replaceTitle(title.withValues(opacity:v)))))]),
    ])));
  Widget _titleLane(double width,double scale)=>SizedBox(width:width,height:44,child:Stack(clipBehavior:Clip.hardEdge,children:[
    Positioned.fill(child:GestureDetector(behavior:HitTestBehavior.opaque,onTapDown:locked?null:(d)=>_cursor((d.localPosition.dx/scale).round()),
      child:ColoredBox(color:Theme.of(context).colorScheme.surfaceContainerHigh))),
    for(final title in project.titles)Positioned(left:(title.startFrame*scale+(_dragId==title.id?_dragDx:0)).clamp(0.0,math.max(0.0,width-title.length*scale)).toDouble(),
      top:4,bottom:4,width:math.max(1.0,title.length*scale),child:GestureDetector(
        onTap:locked?null:()=>setState(()=>_selected=title.id),
        onLongPressStart:locked?null:(_)=>setState((){_selected=title.id;_dragId=title.id;_dragDx=0;}),
        onLongPressMoveUpdate:locked?null:(d)=>setState(()=>_dragDx=d.localOffsetFromOrigin.dx),
        onLongPressCancel:()=>setState((){_dragId=null;_dragDx=0;}),
        onLongPressEnd:locked?null:(_){
          final start=(title.startFrame+(_dragDx/scale).round()).clamp(0,project.duration-title.length).toInt();
          setState((){_dragId=null;_dragDx=0;});
          _edit(()=>project.replaceTitle(title.withValues(startFrame:start,endFrame:start+title.length)),select:title.id);
        },
        child:Container(clipBehavior:Clip.hardEdge,alignment:Alignment.centerLeft,padding:const EdgeInsets.symmetric(horizontal:4),
          decoration:BoxDecoration(color:const Color(0xffa64068),borderRadius:BorderRadius.circular(4),
            border:Border.all(color:_selected==title.id?Colors.white:Colors.transparent,width:2)),
          child:Text(title.text,maxLines:1,overflow:TextOverflow.clip,style:const TextStyle(color:Colors.white,fontSize:11))))),
    Positioned(left:(_playhead*scale).clamp(0.0,math.max(0.0,width-2)).toDouble(),top:0,bottom:0,
      child:IgnorePointer(child:Container(width:2,color:Colors.redAccent))),
  ]));
  Widget _lane(TimelineTrack track,double width,double scale){
    const height=52.0;
    return SizedBox(width:width,height:height,child:Stack(clipBehavior:Clip.hardEdge,children:[
      Positioned.fill(child:GestureDetector(behavior:HitTestBehavior.opaque,onTapDown:locked?null:(d)=>_cursor((d.localPosition.dx/scale).round()),
        child:DecoratedBox(decoration:BoxDecoration(color:Theme.of(context).colorScheme.surfaceContainerHigh,
          border:Border(bottom:BorderSide(color:Theme.of(context).dividerColor)))))),
      for(final pos in project.placements(track))
        Positioned(left:(pos.start*scale+(_dragId==pos.clip.id?_dragDx:0)).clamp(0.0,math.max(0.0,width-pos.clip.length*scale)).toDouble(),
          top:5,bottom:5,width:math.max(1.0,pos.clip.length*scale),
          child:GestureDetector(
            behavior:HitTestBehavior.opaque,
            onTap:locked?null:()=>setState(()=>_selected=pos.clip.id),
            onLongPressStart:locked?null:(_)=>setState((){_selected=pos.clip.id;_dragId=pos.clip.id;_dragDx=0;}),
            onLongPressMoveUpdate:locked?null:(d)=>setState(()=>_dragDx=d.localOffsetFromOrigin.dx),
            onLongPressEnd:locked?null:(_)=>_finishDrag(pos,scale),
            onLongPressCancel:()=>setState((){_dragId=null;_dragDx=0;}),
            child:Tooltip(message:pos.clip.label,child:Container(alignment:Alignment.centerLeft,clipBehavior:Clip.hardEdge,
              padding:const EdgeInsets.symmetric(horizontal:5),
              decoration:BoxDecoration(color:_color(track),borderRadius:BorderRadius.circular(5),
                border:Border.all(color:_selected==pos.clip.id?Colors.white:Colors.transparent,width:2)),
              child:Stack(fit:StackFit.expand,children:[
                if(_showWaves&&_waves.containsKey(_waveKey(pos.clip)))Positioned.fill(child:CustomPaint(painter:_TimelineWavePainter(_waves[_waveKey(pos.clip)]!))),
                Align(alignment:Alignment.topLeft,child:Text(pos.clip.label,maxLines:1,overflow:TextOverflow.clip,textDirection:TextDirection.ltr,
                  style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600))),
              ]))))),
      if(track==TimelineTrack.video)for(final pos in project.placements(track))if(pos.clip.transitionFrames>0)
        Positioned(left:pos.start*scale,top:5,bottom:5,width:math.max(2.0,pos.clip.transitionFrames*scale),
          child:IgnorePointer(child:Container(decoration:BoxDecoration(color:Colors.amber.withValues(alpha:.30),
            border:Border.all(color:Colors.amber))))),
      Positioned(left:(_playhead*scale).clamp(0.0,math.max(0.0,width-2)).toDouble(),top:0,bottom:0,
        child:IgnorePointer(child:Container(width:2,color:Colors.redAccent))),
    ]));
  }
  Widget _timeline()=>Directionality(textDirection:TextDirection.ltr,child:LayoutBuilder(builder:(context,constraints){
    final avail=math.max(140.0,constraints.maxWidth-68);
    final width=avail*_zoom,scale=width/project.duration;
    final tick=math.max(1,(project.duration/(5*_zoom)).ceil());
    return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      SizedBox(width:68,child:Column(children:[
        const SizedBox(height:30,child:Center(child:Icon(Icons.schedule,size:18))),
        for(final t in TimelineTrack.values)SizedBox(height:52,child:Row(children:[
          Icon(_icon(t),size:16,color:_color(t)),const SizedBox(width:3),Expanded(child:Text(_track(t),style:const TextStyle(fontSize:11))) ])),
        const SizedBox(height:44,child:Row(children:[Icon(Icons.title,size:16,color:Color(0xffa64068)),SizedBox(width:3),Text('نص',style:TextStyle(fontSize:11))])),
      ])),
      Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Column(children:[
        SizedBox(width:width,height:30,child:GestureDetector(behavior:HitTestBehavior.opaque,
          onTapDown:locked?null:(d)=>_cursor((d.localPosition.dx/scale).round()),child:Stack(children:[
            for(var f=0;f<project.duration;f+=tick)
              Positioned(left:f*scale,top:2,child:Text(_time(f).substring(0,5),style:const TextStyle(fontSize:10))),
            Positioned(left:(_playhead*scale).clamp(0.0,width-2).toDouble(),bottom:0,child:Container(width:2,height:10,color:Colors.redAccent)),
          ]))),
        for(final t in TimelineTrack.values)_lane(t,width,scale),
        _titleLane(width,scale),
      ]))),
    ]);
  }));
  Future<void> _audioProcessing(TimelineClip clip)async{
    if(locked||!clip.hasAudio||clip.track==TimelineTrack.overlay)return;
    var settings=clip.audioSettings;
    final result=await showDialog<TimelineAudioSettings>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh){
      Widget control(String label,double value,double min,double max,int divisions,void Function(double) change,{String unit=' dB'})=>
        Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('$label: ${value.toStringAsFixed(value==value.roundToDouble()?0:1)}$unit'),
          Slider(value:value,min:min,max:max,divisions:divisions,onChanged:(v)=>refresh(()=>change(v))),
        ]);
      String presetLabel(TimelineAudioPreset p)=>switch(p){
        TimelineAudioPreset.original=>'الأصل دون معالجة',TimelineAudioPreset.cleanSpeech=>'تنقية الكلام',
        TimelineAudioPreset.voiceover=>'التعليق الصوتي',TimelineAudioPreset.music=>'صوت موسيقي متوازن'};
      return AlertDialog(title:const Text('معالجة صوت المقطع'),scrollable:true,content:Column(mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          DropdownButton<TimelineAudioPreset>(isExpanded:true,hint:const Text('تطبيق إعداد جاهز'),
            items:[for(final p in TimelineAudioPreset.values)DropdownMenuItem(value:p,child:Text(presetLabel(p)))],
            onChanged:(p){if(p!=null)refresh(()=>settings=TimelineAudioSettings.preset(p));}),
          const Text('تنظيف الصوت',style:TextStyle(fontWeight:FontWeight.bold)),
          control('تقليل الضوضاء',settings.noiseDb,0,24,24,(v)=>settings=settings.withValues(noiseDb:v)),
          if(settings.noiseDb>0)control('أرضية الضوضاء',settings.noiseFloor,-65,-25,40,(v)=>settings=settings.withValues(noiseFloor:v)),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('إزالة الترددات المنخفضة'),
            subtitle:const Text('الحد من الدمدمة والاهتزاز'),value:settings.highPassHz>0,
            onChanged:(v)=>refresh(()=>settings=settings.withValues(highPassHz:v?80:0))),
          if(settings.highPassHz>0)control('القطع المنخفض',settings.highPassHz.toDouble(),40,200,16,
            (v)=>settings=settings.withValues(highPassHz:v.round()),unit:' Hz'),
          const Divider(),const Text('معادل الترددات EQ',style:TextStyle(fontWeight:FontWeight.bold)),
          control('منخفض · 120 Hz',settings.lowDb,-12,12,24,(v)=>settings=settings.withValues(lowDb:v)),
          control('متوسط · 1 kHz',settings.midDb,-12,12,24,(v)=>settings=settings.withValues(midDb:v)),
          control('مرتفع · 5 kHz',settings.highDb,-12,12,24,(v)=>settings=settings.withValues(highDb:v)),
          const Divider(),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('ضغط الديناميكية'),value:settings.compressor,
            onChanged:(v)=>refresh(()=>settings=settings.withValues(compressor:v))),
          if(settings.compressor)...[
            control('عتبة الضغط',settings.thresholdDb,-36,-8,28,(v)=>settings=settings.withValues(thresholdDb:v)),
            control('نسبة الضغط',settings.ratio,1.5,6,9,(v)=>settings=settings.withValues(ratio:v),unit:':1'),
          ],
          const Text('الإعدادات غير هدّامة. استخدم معاينة قبل/بعد لمقارنة النتيجة.'),
        ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,settings),child:const Text('تطبيق'))]);
    }));
    if(mounted&&result!=null)_edit(()=>project.replace(clip.withValues(audioSettings:result)));
  }
  Future<void> _audioMaster()async{
    if(locked)return;
    var master=project.master;
    final result=await showDialog<TimelineAudioMaster>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('المزيج الصوتي النهائي'),scrollable:true,
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('مستوى المزيج: ${master.gainDb.toStringAsFixed(1)} dB'),
        Slider(value:master.gainDb,min:-12,max:12,divisions:24,onChanged:(v)=>refresh(()=>master=master.withValues(gainDb:v))),
        DropdownButtonFormField<TimelineLoudnessTarget>(value:master.target,isExpanded:true,
          decoration:const InputDecoration(labelText:'هدف الجهارة'),
          items:[for(final t in TimelineLoudnessTarget.values)DropdownMenuItem(value:t,child:Text(t.label,overflow:TextOverflow.ellipsis))],
          onChanged:(t){if(t!=null)refresh(()=>master=master.withValues(target:t));}),
        const SizedBox(height:12),
        const Text('عند تفعيل الهدف يُحلل المزيج كاملًا قبل التصدير ثم يُطبق توحيد الجهارة ومحدد القمم. مستوى المعاينة القصيرة تقريبي.'),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,master),child:const Text('تطبيق'))])));
    if(mounted&&result!=null)_edit(()=>project.withMaster(result));
  }
  bool get _hasAudioProcessing=>project.master.gainDb!=0||project.master.target!=TimelineLoudnessTarget.off||
    project.clips.any((c)=>c.audioSettings.active);
  Future<void> _clearPreviewCache()async{
    if(locked)return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('حذف النسخ المؤقتة؟'),
      content:const Text('سيتم حذف نسخ المعاينة الخفيفة ونتائج المعاينة فقط؛ المشروع والفيديو والصوت الأصلي والتصديرات محفوظة.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
    if(!mounted||yes!=true)return;
    setState(()=>_picking=true);
    try{await TimelinePreviewStorage.clear();if(mounted)setState(()=>_previewInfo='تم تنظيف ذاكرة المعاينة.');}
    catch(e){if(mounted)setState(()=>message='تعذر تنظيف ذاكرة المعاينة: $e');}
    finally{if(mounted)setState(()=>_picking=false);}
  }
  Future<void> _renderTimeline(bool preview,{bool audioBypass=false})async{
    if(locked||_canvas==null)return;
    final snapshot=project,cursor=_playhead,canvas=_canvas!;
    var mode=_previewMode;
    TimelineRenderPlan? plan;
    var previewLimit=180;
    try{
      setState((){_picking=true;_previewInfo='';});
      try{
        await flushDraft();
        if(preview){
          PersonDeviceStatus? status;
          try{status=await PersonMaskBridge.deviceStatus();}catch(_){}
          final block=RenderPerformancePolicy.blocked(status);
          if(block!=null)throw block;
          final policy=RenderPerformancePolicy.fromStatus(status);
          mode=mode.resolve(preferEconomy:policy.economy);
          previewLimit=mode==TimelinePreviewMode.economy?90:180;
        }
        plan=TimelineRenderPlan(project:snapshot,originalCanvas:canvas,
          previewStart:preview?cursor.clamp(0,math.max(0,snapshot.duration-timelineMinFrames)).toInt():null,
          previewMaxEdge:preview?mode.edge:null,audioBypass:preview&&audioBypass,previewFrameLimit:previewLimit);
        plan.validate();
      }finally{if(mounted)setState(()=>_picking=false);}
      if(!mounted||locked||plan==null)return;
      final ready=plan;
      if(preview)setState(()=>_previewInfo='${audioBypass?'قبل المعالجة الصوتية':'بعد المعالجة الصوتية'} · ${mode.label} · ${ready.canvas.width} × ${ready.canvas.height} · ${(ready.durationMs/1000).toStringAsFixed(1)} ث');
      await render(preview,(job,progress)=>job.timeline(ready,progress,useProxies:preview&&mode.useProxies,
        notice:(value){if(mounted)setState(()=>_previewInfo=preview?'${audioBypass?'قبل المعالجة':'بعد المعالجة'} · ${mode.label} — $value':value);}));
    }catch(e){if(mounted)setState(()=>message='تعذر تجهيز المشروع: $e');}
  }
  Future<void> _saveProject()async{
    if(locked)return;
    var name=_projectName;
    final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ المشروع'),
      content:TextFormField(initialValue:name,maxLength:80,decoration:const InputDecoration(labelText:'اسم المشروع'),onChanged:(v)=>name=v),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,name),child:const Text('حفظ'))]));
    if(value==null||!mounted)return;
    try{
      final normalized=TimelineProjectPackage.normalizeName(value);
      setState((){_projectName=normalized;_picking=true;});
      final ok=await saveDraftNow();
      if(mounted)setState(()=>message=ok?'تم حفظ المشروع محليًا.':'لم يُحفظ المشروع؛ راجع تنبيه الحفظ.');
    }catch(e){if(mounted)setState(()=>message='تعذر حفظ المشروع: $e');}
    finally{if(mounted)setState(()=>_picking=false);}
  }
  Widget _selectedPanel(TimelineClip clip){
    final pos=project.placement(clip.id);
    final index=project.lane(TimelineTrack.video).indexWhere((c)=>c.id==clip.id);
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(clip.label,maxLines:1,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.titleMedium),
      Text('الموضع: ${_time(pos.start)} — ${_time(pos.end)}'),
      Text('المصدر: ${_time(clip.inFrame)} — ${_time(clip.outFrame)}'),
      Wrap(spacing:6,runSpacing:4,children:[
        OutlinedButton.icon(onPressed:locked?null:()=>_trim(clip),icon:const Icon(Icons.content_cut),label:const Text('قص رقمي')),
        OutlinedButton.icon(onPressed:locked||_playhead-pos.start<timelineMinFrames||pos.end-_playhead<timelineMinFrames?null:
          (){final id=_id();_edit(()=>project.split(clip.id,_playhead,id),select:id);},icon:const Icon(Icons.call_split),label:const Text('تقسيم عند المؤشر')),
        OutlinedButton.icon(onPressed:locked?null:()=>_edit(()=>project.remove(clip.id)),icon:const Icon(Icons.delete_outline),label:const Text('حذف')),
        if(clip.track==TimelineTrack.video||clip.track==TimelineTrack.overlay)
          OutlinedButton.icon(onPressed:locked?null:()=>_effect(clip),icon:const Icon(Icons.auto_awesome),label:Text(clip.effect?.label??'مؤثر')),
        if(index>0)OutlinedButton.icon(onPressed:locked?null:()=>_transition(clip),icon:const Icon(Icons.swap_horiz),label:Text(clip.transition.label)),
        if(clip.track==TimelineTrack.overlay)OutlinedButton.icon(onPressed:locked?null:()=>_clipMotion(clip),icon:const Icon(Icons.animation),label:const Text('الحركة')),
        if(clip.track!=TimelineTrack.video)OutlinedButton.icon(onPressed:locked?null:()=>_setStart(clip),
          icon:const Icon(Icons.schedule),label:const Text('موضع دقيق')),
        if(clip.track==TimelineTrack.video)...[
          IconButton(tooltip:'تحريك إلى السابق',onPressed:locked||index<=0?null:()=>_edit(()=>project.reorderVideo(clip.id,index-1)),icon:const Icon(Icons.arrow_back)),
          IconButton(tooltip:'تحريك إلى التالي',onPressed:locked||index>=project.lane(TimelineTrack.video).length-1?null:
            ()=>_edit(()=>project.reorderVideo(clip.id,index+1)),icon:const Icon(Icons.arrow_forward)),
        ],
        if(clip.hasAudio&&clip.track!=TimelineTrack.overlay)
          OutlinedButton.icon(onPressed:locked?null:()=>_audioProcessing(clip),icon:const Icon(Icons.tune),
            label:Text(clip.audioSettings.active?'معالجة الصوت مفعّلة':'معالجة الصوت')),
        if(clip.hasAudio&&clip.track!=TimelineTrack.overlay)
          OutlinedButton.icon(onPressed:locked?null:()=>_edit(()=>project.replace(clip.withValues(gain:clip.gain==0?1:0))),
            icon:Icon(clip.gain==0?Icons.volume_up:Icons.volume_off),label:Text(clip.gain==0?'إلغاء الكتم':'كتم')),
      ]),
      if(clip.hasAudio&&clip.track!=TimelineTrack.overlay)Row(children:[
        Text('الصوت ${(((_gainId==clip.id?_pendingGain:null)??clip.gain)*100).round()}%'),
        Expanded(child:Slider(value:(_gainId==clip.id?_pendingGain:null)??clip.gain,max:2,divisions:20,
          onChanged:locked?null:(v)=>setState((){_gainId=clip.id;_pendingGain=v;}),
          onChangeEnd:locked?null:(v){setState((){_gainId=null;_pendingGain=null;});
            _edit(()=>project.replace(clip.withValues(gain:v)));})),
      ]),
      if(clip.track==TimelineTrack.overlay)DropdownButtonFormField<TimelineCorner>(value:clip.corner,
        decoration:const InputDecoration(labelText:'موضع صورة داخل صورة'),
        items:[for(final c in TimelineCorner.values)DropdownMenuItem(value:c,child:Text(_corner(c)))],
        onChanged:locked?null:(c){if(c!=null)_edit(()=>project.replace(clip.withValues(corner:c,clearMotion:true)));}),
    ])));
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(_projectName,maxLines:1,overflow:TextOverflow.ellipsis),actions:[IconButton(tooltip:'حفظ المشروع',onPressed:locked||_history==null?null:_saveProject,icon:const Icon(Icons.save_outlined))]),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(12),children:[
      if(_loading||_picking||_waveBusy)const LinearProgressIndicator(),
      if(_history!=null)...[
        Row(children:[
          Expanded(child:Text('مدة المشروع ${_time(project.duration)}',style:Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip:'تراجع',onPressed:locked||!_history!.canUndo?null:()=>_undo(false),icon:const Icon(Icons.undo)),
          IconButton(tooltip:'إعادة',onPressed:locked||!_history!.canRedo?null:()=>_undo(true),icon:const Icon(Icons.redo)),
        ]),
        Wrap(spacing:6,runSpacing:6,children:[
          for(final t in TimelineTrack.values)OutlinedButton.icon(onPressed:locked||project.clips.length>=12?null:()=>_import(t),
            icon:const Icon(Icons.add),label:Text(_track(t))),
          OutlinedButton.icon(onPressed:locked||project.titles.length>=4?null:_addTitle,icon:const Icon(Icons.title),label:const Text('نص')),
          OutlinedButton.icon(onPressed:locked?null:_loadWaves,icon:const Icon(Icons.graphic_eq),label:Text(_waveBusy?'جاري قراءة الصوت…':'موجات الصوت')),
          if(_showWaves)TextButton(onPressed:locked?null:()=>setState(()=>_showWaves=false),child:const Text('إخفاء الموجات')),
        ]),
        Row(children:[
          Expanded(child:DropdownButton<TimelineAspect>(value:project.aspect,isExpanded:true,
            items:[for(final a in TimelineAspect.values)DropdownMenuItem(value:a,child:Text(_aspect(a)))],
            onChanged:locked?null:(a){if(a!=null)_edit(()=>project.withAspect(a));})),
          FilterChip(label:const Text('التقاط'),selected:_snap,onSelected:locked?null:(v)=>setState(()=>_snap=v)),
          IconButton(tooltip:'تصغير الخط الزمني',onPressed:locked||_zoom==1?null:()=>setState(()=>_zoom~/=2),icon:const Icon(Icons.remove)),
          IconButton(tooltip:'تكبير الخط الزمني',onPressed:locked||_zoom==8?null:()=>setState(()=>_zoom*=2),icon:const Icon(Icons.add)),
        ]),
        _timeline(),
        const SizedBox(height:6),
        const Text('اضغط لتحديد مقطع، واضغط مطولًا واسحب لتحريكه. اختر موقع المؤشر قبل إضافة صوت أو طبقة.'),
        Directionality(textDirection:TextDirection.ltr,child:Row(children:[
          IconButton(tooltip:'إطار سابق',onPressed:locked||_playhead==0?null:()=>_cursor(_playhead-1),icon:const Icon(Icons.skip_previous)),
          Expanded(child:Slider(value:_playhead.toDouble(),max:project.duration.toDouble(),
            onChanged:locked?null:(v)=>_cursor(v.round()))),
          IconButton(tooltip:'إطار تالٍ',onPressed:locked||_playhead==project.duration?null:()=>_cursor(_playhead+1),icon:const Icon(Icons.skip_next)),
          Text(_time(_playhead),style:const TextStyle(fontSize:12)),
        ])),
        if(selected!=null)_selectedPanel(selected!),
        if(selectedTitle!=null)_titlePanel(selectedTitle!),
        ...draftStatus(),
        OutlinedButton.icon(onPressed:locked?null:_audioMaster,icon:const Icon(Icons.graphic_eq),
          label:Text(project.master.target==TimelineLoudnessTarget.off?'المزيج الصوتي النهائي':project.master.target.label)),
        Row(children:[
          Expanded(child:DropdownButtonFormField<TimelinePreviewMode>(value:_previewMode,isExpanded:true,
            decoration:const InputDecoration(labelText:'جودة المعاينة فقط'),
            items:[for(final mode in TimelinePreviewMode.values)DropdownMenuItem(value:mode,child:Text(mode.label))],
            onChanged:locked?null:(mode){if(mode!=null)setState((){_previewMode=mode;_previewInfo='';});})),
          IconButton(onPressed:locked?null:_clearPreviewCache,tooltip:'تنظيف ذاكرة المعاينة',icon:const Icon(Icons.delete_sweep_outlined)),
        ]),
        if(_previewMode==TimelinePreviewMode.automatic||_previewMode==TimelinePreviewMode.economy)const Text('المعاينة الاقتصادية 3 ثوانٍ؛ المتوازنة حتى 6 ثوانٍ. دقة التصدير لا تتأثر.',style:TextStyle(fontSize:12)),
        if(_previewInfo.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(_previewInfo)),
        OutlinedButton.icon(onPressed:locked?null:()=>_renderTimeline(true),icon:const Icon(Icons.play_circle_outline),
          label:Text(_hasAudioProcessing?'معاينة بعد المعالجة':'معاينة سريعة من المؤشر')),
        if(_hasAudioProcessing)OutlinedButton.icon(onPressed:locked?null:()=>_renderTimeline(true,audioBypass:true),
          icon:const Icon(Icons.compare_arrows),label:const Text('معاينة قبل معالجة الصوت')),
        FilledButton.icon(onPressed:locked?null:()=>_renderTimeline(false),icon:const Icon(Icons.check),
          label:const Text('إنشاء الفيديو من الخط الزمني')),
      ],
      ...renderStatus(),
    ])),
  );
}

class _TimelineWavePainter extends CustomPainter{
  const _TimelineWavePainter(this.peaks);
  final List<double> peaks;
  @override
  void paint(Canvas canvas,Size size){
    if(peaks.isEmpty||size.width<2||size.height<4)return;
    final paint=Paint()..color=Colors.white.withValues(alpha:.55)..strokeWidth=1;
    final middle=size.height*.65,amplitude=size.height*.3;
    for(var i=0;i<peaks.length;i++){
      final x=(i+.5)*size.width/peaks.length,a=peaks[i].clamp(0.0,1.0).toDouble()*amplitude;
      canvas.drawLine(Offset(x,middle-a),Offset(x,middle+a),paint);
    }
  }
  @override
  bool shouldRepaint(covariant _TimelineWavePainter oldDelegate)=>!identical(peaks,oldDelegate.peaks);
}
