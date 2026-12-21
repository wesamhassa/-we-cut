import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import '../services/layer_render_plan.dart';
import '../services/media_import_service.dart';
import '../services/multitrack_timeline.dart';
import '../services/pro_export_service.dart';
import '../services/studio_draft_store.dart';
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
  bool get locked=>busy||_loading||_picking;
  TimelineProject get project=>_history!.current;
  TimelineClip? get selected{
    if(_history==null||_selected==null)return null;
    for(final c in project.clips){if(c.id==_selected)return c;}
    return null;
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
  Map<String,dynamic> captureDraft()=>{'project':project.toJson(),'playhead':_playhead,'selected':_selected,'snap':_snap,'zoom':_zoom};
  @override
  void restoreDraft(Map<String,dynamic> data){
    final restored=TimelineProject.fromJson(data['project'] as Map<String,dynamic>);
    final cursor=draftInt(data['playhead'],0,restored.duration);
    final snap=data['snap'] as bool,zoom=draftInt(data['zoom'],1,8);
    if(![1,2,4,8].contains(zoom))throw const FormatException('Invalid zoom');
    final id=data['selected'] as String?;
    _history=TimelineHistory(restored);_playhead=cursor;_snap=snap;_zoom=zoom;
    _selected=restored.clips.any((c)=>c.id==id)?id:null;
  }
  void _sync(){
    _playhead=_playhead.clamp(0,project.duration).toInt();
    if(selected==null)_selected=project.clips.first.id;
  }
  void _edit(TimelineProject Function() edit,{String? select}){
    if(locked)return;
    try{
      final next=edit();
      setState((){
        _history!.push(next);
        if(select!=null)_selected=select;
        _sync();message='';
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
              child:Text(pos.clip.label,maxLines:1,overflow:TextOverflow.clip,textDirection:TextDirection.ltr,
                style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w600)))))),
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
      ])),
      Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Column(children:[
        SizedBox(width:width,height:30,child:GestureDetector(behavior:HitTestBehavior.opaque,
          onTapDown:locked?null:(d)=>_cursor((d.localPosition.dx/scale).round()),child:Stack(children:[
            for(var f=0;f<project.duration;f+=tick)
              Positioned(left:f*scale,top:2,child:Text(_time(f).substring(0,5),style:const TextStyle(fontSize:10))),
            Positioned(left:(_playhead*scale).clamp(0.0,width-2).toDouble(),bottom:0,child:Container(width:2,height:10,color:Colors.redAccent)),
          ]))),
        for(final t in TimelineTrack.values)_lane(t,width,scale),
      ]))),
    ]);
  }));
  Future<void> _renderTimeline(bool preview)async{
    if(locked||_canvas==null)return;
    final plan=TimelineRenderPlan(project:project,originalCanvas:_canvas!,
      previewStart:preview?_playhead.clamp(0,math.max(0,project.duration-timelineMinFrames)).toInt():null);
    try{
      plan.validate();
      setState(()=>_picking=true);
      try{await flushDraft();}finally{if(mounted)setState(()=>_picking=false);}
      if(!mounted||locked)return;
      await render(preview,(job,progress)=>job.timeline(plan,progress));
    }catch(e){if(mounted)setState(()=>message='تعذر تجهيز المشروع: $e');}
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
        if(clip.track!=TimelineTrack.video)OutlinedButton.icon(onPressed:locked?null:()=>_setStart(clip),
          icon:const Icon(Icons.schedule),label:const Text('موضع دقيق')),
        if(clip.track==TimelineTrack.video)...[
          IconButton(tooltip:'تحريك إلى السابق',onPressed:locked||index<=0?null:()=>_edit(()=>project.reorderVideo(clip.id,index-1)),icon:const Icon(Icons.arrow_back)),
          IconButton(tooltip:'تحريك إلى التالي',onPressed:locked||index>=project.lane(TimelineTrack.video).length-1?null:
            ()=>_edit(()=>project.reorderVideo(clip.id,index+1)),icon:const Icon(Icons.arrow_forward)),
        ],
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
        onChanged:locked?null:(c){if(c!=null)_edit(()=>project.replace(clip.withValues(corner:c)));}),
    ])));
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('الخط الزمني')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(12),children:[
      if(_loading||_picking)const LinearProgressIndicator(),
      if(_history!=null)...[
        Row(children:[
          Expanded(child:Text('مدة المشروع ${_time(project.duration)}',style:Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip:'تراجع',onPressed:locked||!_history!.canUndo?null:()=>_undo(false),icon:const Icon(Icons.undo)),
          IconButton(tooltip:'إعادة',onPressed:locked||!_history!.canRedo?null:()=>_undo(true),icon:const Icon(Icons.redo)),
        ]),
        Wrap(spacing:6,runSpacing:6,children:[
          for(final t in TimelineTrack.values)OutlinedButton.icon(onPressed:locked||project.clips.length>=12?null:()=>_import(t),
            icon:const Icon(Icons.add),label:Text(_track(t))),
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
        ...draftStatus(),
        OutlinedButton.icon(onPressed:locked?null:()=>_renderTimeline(true),icon:const Icon(Icons.play_circle_outline),
          label:const Text('معاينة من المؤشر (حتى 6 ثوانٍ)')),
        FilledButton.icon(onPressed:locked?null:()=>_renderTimeline(false),icon:const Icon(Icons.check),
          label:const Text('إنشاء الفيديو من الخط الزمني')),
      ],
      ...renderStatus(),
    ])),
  );
}
