import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../services/layer_render_plan.dart';
import '../services/media_import_service.dart';
import '../services/pro_export_service.dart';
import 'draft_render_studio_state.dart';
import '../services/studio_draft_store.dart';
import 'time_range_dialog.dart';

class _VisualDraft {
  _VisualDraft(this.label,this.file,this.text,this.video,this.sourceMs,this.end);
  final String label;
  final File? file;
  String? text;
  final bool video;
  final int sourceMs;
  int start=0,end;
  LayerTransform from=const LayerTransform(.5,.8,.35),to=const LayerTransform(.5,.8,.35);
  double opacity=1;
  bool darkBackground=true;
  bool gold=false;
}
class _AudioDraft {
  _AudioDraft(this.label,this.file,this.sourceMs,this.end);
  final String label;
  final File file;
  final int sourceMs;
  int start=0,end;
  double gain=1;
}

class LayerStudioScreen extends StatefulWidget {
  const LayerStudioScreen({super.key,required this.source});
  final File source;
  @override
  State<LayerStudioScreen> createState()=>_LayerStudioState();
}

class _LayerStudioState extends DraftRenderStudioState<LayerStudioScreen>{
  final _visuals=<_VisualDraft>[];
  final _audio=<_AudioDraft>[];
  bool _loading=true,_picking=false,_baseAudio=false,_keepAudio=true;
  int _duration=0,_previewStart=0;
  LayerCanvas? _canvas;
  bool get locked=>busy||_loading||_picking;
  bool get canRender=>!locked&&_canvas!=null&&(_visuals.isNotEmpty||_audio.isNotEmpty);

  @override
  void initState(){super.initState();unawaited(_initialize());}
  Future<void> _initialize()async{
    final controller=VideoPlayerController.file(widget.source);
    try{
      final media=await ProExportMedia.probe(widget.source);
      if(!media.hasVideo||media.durationMs<200)throw Exception('فيديو غير صالح');
      await controller.initialize();
      final size=controller.value.size;
      final ratio=controller.value.aspectRatio;
      final edge=(size.width>size.height?size.width:size.height).round().clamp(144,1920).toInt();
      final canvas=LayerCanvas.fromAspect(ratio,maxEdge:edge~/2*2);
      if(mounted){setState((){_duration=media.durationMs;_baseAudio=media.hasAudio;_canvas=canvas;});await initializeDraft();}
    }catch(e){if(mounted)setState(()=>message='تعذر فتح الفيديو: $e');}
    finally{await controller.dispose();if(mounted)setState(()=>_loading=false);}
  }

  @override
  StudioDraftKind get draftKind=>StudioDraftKind.layers;
  @override
  File get draftSource=>widget.source;
  @override
  List<String> get draftAssets=>[for(final v in _visuals)if(v.file!=null)v.file!.path,for(final a in _audio)a.file.path];
  Map<String,dynamic> _transformData(LayerTransform t)=>{'x':t.x,'y':t.y,'size':t.size};
  LayerTransform _restoreTransform(Object? data){
    final d=data as Map<String,dynamic>;
    final t=LayerTransform(draftNumber(d['x'],0,1),draftNumber(d['y'],0,1),draftNumber(d['size'],.1,1));
    t.validate();return t;
  }
  @override
  Map<String,dynamic> captureDraft()=>{'keepAudio':_keepAudio,'previewStart':_previewStart,
    'visuals':_visuals.map((v)=>{'label':v.label,'file':v.file?.path,'text':v.text,'video':v.video,'sourceMs':v.sourceMs,
      'start':v.start,'end':v.end,'from':_transformData(v.from),'to':_transformData(v.to),'opacity':v.opacity,
      'dark':v.darkBackground,'gold':v.gold}).toList(),
    'audio':_audio.map((a)=>{'label':a.label,'file':a.file.path,'sourceMs':a.sourceMs,'start':a.start,'end':a.end,'gain':a.gain}).toList()};
  @override
  void restoreDraft(Map<String,dynamic> d){
    final rawV=d['visuals'] as List,rawA=d['audio'] as List;
    if(rawV.length>6||rawA.length>3)throw const FormatException('Too many layers');
    final visuals=<_VisualDraft>[],audio=<_AudioDraft>[];
    final keep=d['keepAudio'] as bool;
    final preview=draftInt(d['previewStart'],0,_duration-200);
    for(final raw in rawV){
      final v=raw as Map<String,dynamic>;
      final file=v['file']==null?null:File(draftString(v['file']));
      final text=v['text']==null?null:draftString(v['text'],max:400);
      final video=v['video'] as bool;
      if((file==null)==(text==null)||video&&file==null)throw const FormatException('Invalid layer source');
      final sourceMs=draftInt(v['sourceMs'],200,2147483647);
      final end=draftInt(v['end'],200,_duration),start=draftInt(v['start'],0,end-200);
      final draft=_VisualDraft(draftString(v['label']),file,text,video,sourceMs,end)
        ..start=start..from=_restoreTransform(v['from'])..to=_restoreTransform(v['to'])
        ..opacity=draftNumber(v['opacity'],0,1)..darkBackground=(v['dark'] as bool)..gold=(v['gold'] as bool);
      VisualLayer(source:file?.path??'text',isVideo:video,sourceDurationMs:video?sourceMs:null,
        startMs:start,endMs:end,from:draft.from,to:draft.to,opacity:draft.opacity).validate(_duration);
      if(end-start>sourceMs)throw const FormatException('Layer timing changed');
      visuals.add(draft);
    }
    for(final raw in rawA){
      final a=raw as Map<String,dynamic>;
      final sourceMs=draftInt(a['sourceMs'],200,2147483647);
      final end=draftInt(a['end'],200,_duration),start=draftInt(a['start'],0,end-200);
      final file=File(draftString(a['file']));
      final draft=_AudioDraft(draftString(a['label']),file,sourceMs,end)..start=start..gain=draftNumber(a['gain'],0,2);
      AudioLayer(source:file.path,startMs:start,endMs:end,sourceDurationMs:sourceMs,gain:draft.gain).validate(_duration);
      audio.add(draft);
    }
    _keepAudio=keep;_previewStart=preview;
    _visuals..clear()..addAll(visuals);_audio..clear()..addAll(audio);
  }

  Future<void> _pick(FileType type)async{
    if(locked||_canvas==null||(type==FileType.audio?_audio.length>=3:_visuals.length>=6))return;
    setState(()=>_picking=true);
    File? file;
    var accepted=false;
    try{
      final result=await FilePicker.platform.pickFiles(type:type);
      if(result==null||!mounted)return;
      final picked=result.files.single;
      file=await MediaImportService.importPickedFile(pickedFile:picked,subFolder:'layers',prefix:'layer',
        fallbackExtension:type==FileType.image?'png':type==FileType.audio?'m4a':'mp4');
      final int sourceMs;
      if(type==FileType.image){
        final codec=await ui.instantiateImageCodec(await file.readAsBytes(),targetWidth:64);
        try{final frame=await codec.getNextFrame();frame.image.dispose();}
        finally{codec.dispose();}
        sourceMs=_duration;
      }else{
        final media=await ProExportMedia.probe(file);
        if((type==FileType.audio&&!media.hasAudio)||(type==FileType.video&&!media.hasVideo)||media.durationMs<200){
          throw Exception('الوسائط لا تحتوي المسار المطلوب');
        }
        sourceMs=media.durationMs;
      }
      if(!mounted)return;
      final end=_duration<sourceMs?_duration:sourceMs;
      final imported=file;
      setState((){
        if(type==FileType.audio){_audio.add(_AudioDraft(picked.name,imported,sourceMs,end));}
        else{_visuals.add(_VisualDraft(picked.name,imported,null,type==FileType.video,sourceMs,end));}
        message='';
      });
      accepted=true;
    }catch(e){if(mounted)setState(()=>message='تعذر استيراد الطبقة: $e');}
    finally{
      if(file!=null&&!accepted){try{await file.delete();}catch(_){}}
      if(mounted)setState(()=>_picking=false);
    }
  }

  Future<void> _addText([_VisualDraft? draft])async{
    if(locked||_canvas==null||(draft==null&&_visuals.length>=6))return;
    var value=draft?.text??'';
    final controller=TextEditingController(text:value);
    final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('طبقة نصية'),content:TextField(controller:controller,maxLength:400,maxLines:5,
        autofocus:true,onChanged:(v)=>value=v,decoration:const InputDecoration(hintText:'اكتب النص هنا')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:(){if(value.trim().isNotEmpty)Navigator.pop(ctx,value.trim());},child:const Text('حفظ'))]));
    controller.dispose();
    if(!mounted||result==null)return;
    setState((){
      if(draft!=null){draft.text=result;}
      else{_visuals.add(_VisualDraft('نص',null,result,false,_duration,_duration<5000?_duration:5000));}
    });
  }

  String _time(int ms){
    final d=Duration(milliseconds:ms);
    return '${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,"0")}.${(ms%1000).toString().padLeft(3,"0")}';
  }
  Future<void> _range(int start,int end,int maxSpan,void Function(int,int) apply)async{
    final range=await editTimeRange(context,RangeValues(start.toDouble(),end.toDouble()),_duration.toDouble());
    if(!mounted||range==null||locked)return;
    final a=range.start.round(),b=range.end.round();
    if(b-a<200||b-a>maxSpan){
      setState(()=>message='اختر مدة لا تقل عن 0.2 ثانية ولا تتجاوز مدة الوسيط.');
      return;
    }
    setState((){apply(a,b);_previewStart=a.clamp(0,_duration-200).toInt();message='';});
  }
  void _move(int index,int step){
    final dest=index+step;
    if(locked||dest<0||dest>=_visuals.length)return;
    setState(()=>_visuals.insert(dest,_visuals.removeAt(index)));
  }

  Future<File> _rasterText(_VisualDraft draft)async{
    final content=draft.text!;
    final direction=RegExp(r'[\u0600-\u08ff]').hasMatch(content)?TextDirection.rtl:TextDirection.ltr;
    final painter=TextPainter(text:TextSpan(text:content,style:TextStyle(
      color:draft.gold?const Color(0xffffd875):Colors.white,fontSize:64,fontWeight:FontWeight.w700,
      shadows:const [Shadow(color:Colors.black87,blurRadius:3,offset:Offset(1,2))])),
      textDirection:direction,textAlign:TextAlign.center,maxLines:6)..layout(maxWidth:960);
    try{
      if(painter.didExceedMaxLines)throw Exception('قسّم النص الطويل على أكثر من طبقة.');
      final width=(painter.width+48).ceil(),height=(painter.height+36).ceil();
      final recorder=ui.PictureRecorder();
      final canvas=Canvas(recorder);
      if(draft.darkBackground)canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0,0,width.toDouble(),height.toDouble()),const Radius.circular(16)),Paint()..color=const Color(0xc9000000));
      painter.paint(canvas,const Offset(24,18));
      final picture=recorder.endRecording();
      final image=await picture.toImage(width,height);
      picture.dispose();
      try{
        final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
        if(bytes==null)throw Exception('تعذر تجهيز النص');
        final dir=await getTemporaryDirectory();
        final output=File(p.join(dir.path,'wecut_text_${DateTime.now().microsecondsSinceEpoch}.png'));
        try{await output.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes),flush:true);return output;}
        catch(_){try{if(await output.exists())await output.delete();}catch(_){}rethrow;}
      }finally{image.dispose();}
    }finally{painter.dispose();}
  }

  Future<void> _renderLayers(bool preview)async{
    if(!canRender)return;
    await flushDraft();
    if(!mounted||!canRender)return;
    await render(preview,(job,report)async{
      final temps=<File>[];
      try{
        final visuals=<VisualLayer>[];
        for(final draft in _visuals){
          final file=draft.file??await _rasterText(draft);
          if(draft.file==null)temps.add(file);
          visuals.add(VisualLayer(source:file.path,isVideo:draft.video,startMs:draft.start,endMs:draft.end,
            sourceDurationMs:draft.video?draft.sourceMs:null,from:draft.from,to:draft.to,opacity:draft.opacity));
        }
        final plan=LayerRenderPlan(source:widget.source.path,sourceMs:_duration,canvas:_canvas!,
          baseHasAudio:_baseAudio,keepBaseAudio:_keepAudio,visuals:visuals,
          audio:_audio.map((a)=>AudioLayer(source:a.file.path,startMs:a.start,endMs:a.end,sourceDurationMs:a.sourceMs,gain:a.gain)).toList(),
          previewStartMs:preview?_previewStart:null);
        return await job.layers(plan,report);
      }finally{for(final file in temps){try{await file.delete();}catch(_){}}}
    });
  }

  Widget _slider(String label,double value,double min,double max,void Function(double) change)=>Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('$label: ${(value*100).round()}%'),
      Slider(value:value,min:min,max:max,divisions:((max-min)*100).round(),onChanged:locked?null:(v)=>setState(()=>change(v))),
    ]);
  Widget _transform(String title,LayerTransform t,void Function(LayerTransform) update)=>Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:Theme.of(context).textTheme.titleSmall),
      _slider('أفقي (من اليسار)',t.x,0,1,(v)=>update(t.withValues(x:v))),
      _slider('رأسي (من الأعلى)',t.y,0,1,(v)=>update(t.withValues(y:v))),
      _slider('الحجم',t.size,.1,1,(v)=>update(t.withValues(size:v))),
    ]);
  Widget _visualCard(int index){
    final draft=_visuals[index];
    return Card(key:ObjectKey(draft),child:ExpansionTile(
      leading:Icon(draft.text!=null?Icons.text_fields:draft.video?Icons.video_library:Icons.image_outlined),
      title:Text(draft.text??draft.label,maxLines:1,overflow:TextOverflow.ellipsis),
      subtitle:Text('${_time(draft.start)} – ${_time(draft.end)}  •  طبقة ${index+1}'),
      childrenPadding:const EdgeInsets.all(12),
      children:[
        Wrap(spacing:4,children:[
          IconButton(tooltip:'نقل للأمام',onPressed:locked||index==_visuals.length-1?null:()=>_move(index,1),icon:const Icon(Icons.arrow_upward)),
          IconButton(tooltip:'نقل للخلف',onPressed:locked||index==0?null:()=>_move(index,-1),icon:const Icon(Icons.arrow_downward)),
          IconButton(tooltip:'حذف الطبقة',onPressed:locked?null:()=>setState(()=>_visuals.removeAt(index)),icon:const Icon(Icons.delete_outline)),
          TextButton(onPressed:locked?null:()=>_range(draft.start,draft.end,draft.sourceMs,(a,b){draft.start=a;draft.end=b;}),child:const Text('توقيت الطبقة')),
          if(draft.text!=null)TextButton(onPressed:locked?null:()=>_addText(draft),child:const Text('تحرير النص')),
        ]),
        if(draft.text!=null)...[
          SwitchListTile(title:const Text('خلفية داكنة'),value:draft.darkBackground,onChanged:locked?null:(v)=>setState(()=>draft.darkBackground=v)),
          SwitchListTile(title:const Text('لون ذهبي'),value:draft.gold,onChanged:locked?null:(v)=>setState(()=>draft.gold=v)),
        ],
        _slider('الشفافية (الظهور)',draft.opacity,0,1,(v)=>draft.opacity=v),
        _transform('إطار البداية',draft.from,(v)=>draft.from=v),
        TextButton(onPressed:locked?null:()=>setState(()=>draft.to=draft.from),child:const Text('نسخ البداية إلى النهاية')),
        _transform('إطار النهاية',draft.to,(v)=>draft.to=v),
      ],
    ));
  }
  Widget _audioCard(int index){
    final draft=_audio[index];
    return Card(key:ObjectKey(draft),child:ExpansionTile(
      leading:const Icon(Icons.graphic_eq),title:Text(draft.label,maxLines:1,overflow:TextOverflow.ellipsis),
      subtitle:Text('${_time(draft.start)} – ${_time(draft.end)}'),
      childrenPadding:const EdgeInsets.all(12),children:[
        Wrap(children:[
          TextButton(onPressed:locked?null:()=>_range(draft.start,draft.end,draft.sourceMs,(a,b){draft.start=a;draft.end=b;}),child:const Text('توقيت المسار')),
          IconButton(tooltip:'حذف المسار',onPressed:locked?null:()=>setState(()=>_audio.removeAt(index)),icon:const Icon(Icons.delete_outline)),
        ]),
        _slider('مستوى الصوت',draft.gain,0,2,(v)=>draft.gain=v),
      ],
    ));
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy&&!_picking,child:Scaffold(
    appBar:AppBar(title:const Text('استوديو الطبقات')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_loading||_picking)const LinearProgressIndicator(),
      if(_canvas!=null)...[
        Text('${_canvas!.width} × ${_canvas!.height} · ${_time(_duration)}',style:Theme.of(context).textTheme.titleMedium),
        const SizedBox(height:8),
        Text('الطبقات المرئية (${_visuals.length}/6)',style:Theme.of(context).textTheme.titleLarge),
        const Text('آخر طبقة في القائمة تظهر في المقدمة.'),
        Wrap(spacing:8,runSpacing:4,children:[
          OutlinedButton.icon(onPressed:locked||_visuals.length>=6?null:()=>_pick(FileType.image),icon:const Icon(Icons.add_photo_alternate_outlined),label:const Text('صورة / شعار')),
          OutlinedButton.icon(onPressed:locked||_visuals.length>=6?null:()=>_pick(FileType.video),icon:const Icon(Icons.video_library_outlined),label:const Text('فيديو داخل فيديو')),
          OutlinedButton.icon(onPressed:locked||_visuals.length>=6?null:()=>_addText(),icon:const Icon(Icons.text_fields),label:const Text('نص')),
        ]),
        for(var i=0;i<_visuals.length;i++)_visualCard(i),
        const Divider(),
        Text('المسارات الصوتية (${_audio.length}/3)',style:Theme.of(context).textTheme.titleLarge),
        if(_baseAudio)SwitchListTile(title:const Text('الاحتفاظ بصوت الفيديو الأساسي'),value:_keepAudio,onChanged:locked?null:(v)=>setState(()=>_keepAudio=v)),
        OutlinedButton.icon(onPressed:locked||_audio.length>=3?null:()=>_pick(FileType.audio),icon:const Icon(Icons.audio_file),label:const Text('إضافة مسار صوتي')),
        for(var i=0;i<_audio.length;i++)_audioCard(i),
        const Divider(),
        Text('بداية المعاينة: ${_time(_previewStart)} · حتى 6 ثوانٍ'),
        if(_duration>200)Slider(value:_previewStart.toDouble(),max:(_duration-200).toDouble(),
          onChanged:locked?null:(v)=>setState(()=>_previewStart=v.round())),
        OutlinedButton.icon(onPressed:canRender?()=>_renderLayers(true):null,icon:const Icon(Icons.play_arrow),label:const Text('معاينة التركيب')),
        FilledButton.icon(onPressed:canRender?()=>_renderLayers(false):null,icon:const Icon(Icons.layers_outlined),label:const Text('إنشاء نسخة مركبة')),
      ],
      ...draftStatus(),
      ...renderStatus(),
    ])),
  ));
}
