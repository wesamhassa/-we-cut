import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../services/effects_render_service.dart';
import '../services/layer_render_plan.dart';
import '../services/media_import_service.dart';
import '../services/motion_tracker.dart';
import '../services/pro_export_service.dart';
import '../services/smart_edit_plan.dart';
import '../services/native_filter_policy.dart';
import 'draft_render_studio_state.dart';
import '../services/studio_draft_store.dart';
import 'person_isolation_screen.dart';

class SmartStudioScreen extends StatefulWidget {
  const SmartStudioScreen({super.key,required this.source});
  final File source;
  @override
  State<SmartStudioScreen> createState()=>_SmartStudioState();
}

class _SmartStudioState extends DraftRenderStudioState<SmartStudioScreen>{
  VideoPlayerController? _player;
  LayerCanvas? _canvas;
  ProExportMedia? _media;
  Set<String>? _available;
  bool _loading=true,_picking=false,_stabilize=false,_deflicker=false,_despill=true,_track=false;
  double _denoise=0,_sharpen=0,_balance=0,_similarity=.20,_softness=.08;
  KeyScreen? _key;
  SmartBackdrop _backdrop=SmartBackdrop.dark;
  File? _background;
  int _previewStart=0;
  int _x=64,_y=36,_width=32,_height=18;
  MotionTrack? _lastTrack;
  bool get locked=>busy||_loading||_picking;
  bool get _ready=>_media!=null&&_canvas!=null;
  bool supports(String name)=>_available?.contains(name)??true;
  bool get trackingSupported=>supports('sendcmd')&&supports('drawbox');
  bool get keySupported=>supports('chromakey')&&supports('overlay');
  bool get canRender=>!locked&&_ready&&(_key==null||_backdrop!=SmartBackdrop.image||_background!=null)&&
    (_stabilize||_deflicker||_denoise>0||_sharpen>0||_balance!=0||_key!=null||_track);

  @override
  void initState(){super.initState();unawaited(_initialize());}
  Future<void> _initialize()async{
    final player=VideoPlayerController.file(widget.source);
    _player=player;
    try{
      final media=await ProExportMedia.probe(widget.source);
      if(!media.hasVideo||media.durationMs<200)throw Exception('الفيديو غير صالح');
      await player.initialize();
      await player.seekTo(Duration.zero);
      final available=await EffectsCapabilities.filters();
      if(!mounted)return;
      final size=player.value.size;
      final edge=(size.width>size.height?size.width:size.height).round().clamp(144,1920).toInt();
      setState((){
        _media=media;
        _canvas=LayerCanvas.fromAspect(player.value.aspectRatio,maxEdge:edge~/2*2);
        _available=available;
        _despill=supports('despill');
      });
      await initializeDraft();
    }catch(e){if(mounted)setState(()=>message='تعذر فتح الاستوديو: $e');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  @override
  void dispose(){final player=_player;if(player!=null)unawaited(player.dispose());super.dispose();}

  @override
  StudioDraftKind get draftKind=>StudioDraftKind.smart;
  @override
  File get draftSource=>widget.source;
  @override
  List<String> get draftAssets=>[if(_background!=null)_background!.path];
  @override
  Map<String,dynamic> captureDraft()=>{'stabilize':_stabilize,'deflicker':_deflicker,'despill':_despill,'track':_track,
    'denoise':_denoise,'sharpen':_sharpen,'balance':_balance,'similarity':_similarity,'softness':_softness,
    'key':_key?.name,'backdrop':_backdrop.name,'background':_background?.path,'previewStart':_previewStart,
    'x':_x,'y':_y,'width':_width,'height':_height};
  @override
  void restoreDraft(Map<String,dynamic> d){
    final stabilize=d['stabilize'] as bool,track=d['track'] as bool,deflicker=d['deflicker'] as bool,despill=d['despill'] as bool;
    if(stabilize&&track)throw const FormatException('Incompatible effects');
    final denoise=draftNumber(d['denoise'],0,1),sharpen=draftNumber(d['sharpen'],0,1),balance=draftNumber(d['balance'],-1,1);
    final similarity=draftNumber(d['similarity'],.01,.6),softness=draftNumber(d['softness'],0,.4);
    final key=d['key']==null?null:KeyScreen.values.byName(d['key'] as String);
    final backdrop=SmartBackdrop.values.byName(d['backdrop'] as String);
    final background=d['background']==null?null:File(draftString(d['background']));
    final region=TrackRegion(draftInt(d['x'],0,160),draftInt(d['y'],0,90),draftInt(d['width'],12,64),draftInt(d['height'],10,48));
    region.validate();
    final preview=draftInt(d['previewStart'],0,_media!.durationMs-200);
    _stabilize=stabilize;_track=track;_deflicker=deflicker;_despill=despill;_denoise=denoise;_sharpen=sharpen;
    _balance=balance;_similarity=similarity;_softness=softness;_key=key;_backdrop=backdrop;_background=background;
    _previewStart=preview;_x=region.x;_y=region.y;_width=region.width;_height=region.height;_lastTrack=null;
  }

  Future<void> _openPersonIsolation()async{
    if(locked||!_ready)return;
    await flushDraft();
    if(!mounted||locked)return;
    final result=await Navigator.push<File>(context,MaterialPageRoute(builder:(_)=>PersonIsolationScreen(source:widget.source)));
    if(!mounted||result==null)return;
    Navigator.pop(context,result);
  }

  Future<void> _pickBackground()async{
    if(locked)return;
    setState(()=>_picking=true);
    try{
      final picked=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['png','jpg','jpeg']);
      if(picked==null||!mounted)return;
      final file=await MediaImportService.importPickedFile(pickedFile:picked.files.single,subFolder:'smart_backgrounds',prefix:'background',fallbackExtension:'png');
      if(mounted)setState(()=>_background=file);
    }catch(e){if(mounted)setState(()=>message='تعذر استيراد الخلفية: $e');}
    finally{if(mounted)setState(()=>_picking=false);}
  }

  void _position(double nx,double ny){
    setState((){
      _x=(nx*160-_width/2).round().clamp(0,160-_width).toInt();
      _y=(ny*90-_height/2).round().clamp(0,90-_height).toInt();
      _lastTrack=null;
    });
  }
  void _resize(double v){
    setState((){
      final oldX=_x+_width/2,oldY=_y+_height/2;
      _width=v.round();_height=(_width*90/160).round().clamp(10,48).toInt();
      _x=(oldX-_width/2).round().clamp(0,160-_width).toInt();
      _y=(oldY-_height/2).round().clamp(0,90-_height).toInt();
      _lastTrack=null;
    });
  }
  String _time(int ms){
    final d=Duration(milliseconds:ms);
    return '${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,'0')}.${(ms%1000).toString().padLeft(3,'0')}';
  }

  Future<void> _run(bool preview)async{
    if(!canRender)return;
    await flushDraft();
    if(!mounted||!canRender)return;
    await render(preview,(job,report)async{
      MotionTrack? motion;
      if(_track){
        motion=await job.analyzeMotion(widget.source,TrackRegion(_x,_y,_width,_height),_media!.durationMs,(v)=>report(v*.25));
        if(mounted)setState(()=>_lastTrack=motion);
        if(motion.points.length<2)throw Exception('تعذر التتبع الموثوق. اختر منطقة أكثر تميزًا.');
      }
      final plan=SmartEditPlan(source:widget.source.path,sourceMs:_media!.durationMs,canvas:_canvas!,hasAudio:_media!.hasAudio,
        stabilize:_stabilize,deflicker:_deflicker,denoise:_denoise,sharpness:_sharpen,balance:_balance,
        keyScreen:_key,backdrop:_backdrop,backgroundImage:_background?.path,similarity:_similarity,softness:_softness,
        despill:_despill,track:motion,previewStartMs:preview?_previewStart:null);
      final available=_available;
      if(available!=null){
        final missing=plan.requiredFilters.difference(available);
        if(missing.isNotEmpty)throw Exception('مرشحات غير متاحة في هذه النسخة: ${missing.join(', ')}');
      }
      return job.smart(plan,(v)=>report(_track ? .25+v*.75 : v));
    });
  }

  Widget _slider(String label,double val,double min,double max,void Function(double) change,{String? filter})=>Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('$label: ${(val*100).round()}%'),
      Slider(value:val,min:min,max:max,divisions:((max-min)*100).round(),onChanged:locked||(filter!=null&&!supports(filter))?null:(v)=>setState(()=>change(v))),
    ]);
  Widget _heading(String s)=>Padding(padding:const EdgeInsets.only(top:12,bottom:4),child:Text(s,style:Theme.of(context).textTheme.titleLarge));
  Widget _toggle(String title,String filter,bool value,void Function(bool) change,{String? subtitle})=>SwitchListTile(
    title:Text(title),subtitle:subtitle==null&&supports(filter)?null:Text(supports(filter)?subtitle!:'غير متاح في محرك هذا الجهاز'),
    value:value,onChanged:locked||!supports(filter)?null:(v)=>setState(()=>change(v)));
  String _backdropName(SmartBackdrop b)=>switch(b){SmartBackdrop.dark=>'داكنة',SmartBackdrop.white=>'بيضاء',SmartBackdrop.blue=>'زرقاء',SmartBackdrop.image=>'صورة من الجهاز'};

  Widget _target(){
    final player=_player;
    if(player==null||!player.value.isInitialized)return const SizedBox.shrink();
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:360,maxHeight:280),
      child:AspectRatio(aspectRatio:player.value.aspectRatio,child:LayoutBuilder(builder:(context,box){
        final w=box.maxWidth,h=box.maxHeight;
        return GestureDetector(behavior:HitTestBehavior.opaque,onTapDown:locked?null:(e)=>_position(e.localPosition.dx/w,e.localPosition.dy/h),
          child:Stack(children:[
            Positioned.fill(child:VideoPlayer(player)),
            Positioned(left:_x*w/160,top:_y*h/90,width:_width*w/160,height:_height*h/90,
              child:IgnorePointer(child:Container(decoration:BoxDecoration(border:Border.all(color:Colors.yellow,width:2))))),
          ]));
      })),
    ));
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy&&!_picking,child:Scaffold(
    appBar:AppBar(title:const Text('المونتاج الذكي')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_loading||_picking)const LinearProgressIndicator(),
      if(_ready)...[
        Text('${_canvas!.width} × ${_canvas!.height} · ${_time(_media!.durationMs)}',style:Theme.of(context).textTheme.titleMedium),
        _heading('تحسين الصورة'),
        _toggle('تثبيت الاهتزاز','deshake',_stabilize,(v){_stabilize=v;if(v)_track=false;},subtitle:'يعالج الاهتزازات الأفقية والرأسية الصغيرة'),
        _toggle('تخفيف وميض الإضاءة','deflicker',_deflicker,(v)=>_deflicker=v),
        _slider('تقليل التشويش',_denoise,0,1,(v)=>_denoise=v,filter:NativeFilterPolicy.denoiseFilter),
        _slider('حدة التفاصيل',_sharpen,0,1,(v)=>_sharpen=v,filter:'unsharp'),
        _slider('الإضاءة والتباين',_balance,-1,1,(v)=>_balance=v,filter:NativeFilterPolicy.colorFilter),
        const Divider(),
        _heading('تغيير الخلفية'),
        FilledButton.tonalIcon(onPressed:locked?null:_openPersonIsolation,icon:const Icon(Icons.person_outline),label:const Text('عزل الأشخاص دون شاشة خضراء')),
        if(!keySupported)const Text('مرشح إزالة لون الخلفية غير متاح على هذا المحرك.'),
        SegmentedButton<String>(segments:const [
          ButtonSegment(value:'off',label:Text('بدون')),
          ButtonSegment(value:'green',label:Text('خضراء')),
          ButtonSegment(value:'blue',label:Text('زرقاء')),
        ],selected:{_key?.name??'off'},onSelectionChanged:locked||!keySupported?null:(s)=>setState(()=>_key=s.first=='off'?null:KeyScreen.values.byName(s.first))),
        if(_key!=null)...[
          const Text('إزالة لون محدد؛ لا تعزل الأشخاص من خلفيات عادية.'),
          DropdownButtonFormField<SmartBackdrop>(initialValue:_backdrop,decoration:const InputDecoration(labelText:'الخلفية البديلة'),
            items:SmartBackdrop.values.map((b)=>DropdownMenuItem(value:b,child:Text(_backdropName(b)))).toList(),
            onChanged:locked?null:(b){if(b!=null)setState(()=>_backdrop=b);}),
          if(_backdrop==SmartBackdrop.image)OutlinedButton.icon(onPressed:locked?null:_pickBackground,
            icon:const Icon(Icons.image_outlined),label:Text(_background==null?'اختيار صورة':p.basename(_background!.path),overflow:TextOverflow.ellipsis)),
          _slider('حساسية اللون',_similarity,.01,.6,(v)=>_similarity=v),
          _slider('نعومة الحواف',_softness,0,.4,(v)=>_softness=v),
          _toggle('إزالة انعكاس لون الخلفية','despill',_despill,(v)=>_despill=v),
        ],
        const Divider(),
        _heading('تتبع الحركة'),
        SwitchListTile(title:const Text('متابعة منطقة بعلامة مرئية'),
          subtitle:Text(trackingSupported?'أول 30 ثانية كحد أقصى؛ يتوقف عند فقدان المنطقة':'غير متاح على محرك هذا الجهاز'),
          value:_track,onChanged:locked||!trackingSupported||_media!.durationMs<400?null:(v)=>setState((){_track=v;if(v)_stabilize=false;})),
        if(_track)...[
          const Text('اضغط على منطقة واضحة في الإطار الأول. لا يستخدم التتبع كشف الوجوه أو تحديد الهوية.'),
          _target(),
          Text('حجم منطقة التتبع: $_width'),
          Slider(value:_width.toDouble(),min:18,max:64,divisions:46,onChanged:locked?null:_resize),
          if(_lastTrack!=null)Text(_lastTrack!.lost?'توقف التتبع عند ${_time(_lastTrack!.endMs)} لفقدان الثقة.':'تتبع موثوق حتى ${_time(_lastTrack!.endMs)}.'),
          const Text('لا يُجمع تثبيت الاهتزاز مع تتبع المنطقة في المعالجة نفسها.'),
        ],
        const Divider(),
        Text('بداية المعاينة: ${_time(_previewStart)} • حتى 6 ثوانٍ'),
        if(_media!.durationMs>200)Slider(value:_previewStart.toDouble(),max:(_media!.durationMs-200).toDouble(),
          onChanged:locked?null:(v)=>setState(()=>_previewStart=v.round())),
        OutlinedButton.icon(onPressed:canRender?()=>_run(true):null,icon:const Icon(Icons.play_arrow),label:const Text('معاينة المعالجة')),
        FilledButton.icon(onPressed:canRender?()=>_run(false):null,icon:const Icon(Icons.auto_fix_high),label:const Text('إنشاء فيديو محسّن')),
      ],
      ...draftStatus(),
      ...renderStatus(),
    ])),
  ));
}
