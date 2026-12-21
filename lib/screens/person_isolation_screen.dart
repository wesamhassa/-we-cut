import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../services/effects_render_service.dart';
import '../services/layer_render_plan.dart';
import '../services/media_import_service.dart';
import '../services/person_isolation_plan.dart';
import '../services/person_mask_bridge.dart';
import '../services/pro_export_service.dart';
import 'effects_studio_screen.dart';
import 'time_range_dialog.dart';

class PersonIsolationScreen extends StatefulWidget{
  const PersonIsolationScreen({super.key,required this.source});
  final File source;
  @override
  State<PersonIsolationScreen> createState()=>_PersonIsolationState();
}

class _PersonIsolationState extends RenderStudioState<PersonIsolationScreen>{
  bool _loading=true,_picking=false,_available=false;
  Set<String>? _filters;
  ProExportMedia? _media;
  LayerCanvas? _canvas;
  int _start=0,_end=0;
  PersonBackground _background=PersonBackground.blur;
  PersonQuality _quality=PersonQuality.balanced;
  PersonDeviceStatus? _device;
  File? _image;
  double _threshold=.5,_feather=.12,_blur=.6;
  bool get locked=>busy||_loading||_picking;
  bool get ready=>_available&&_media!=null&&_canvas!=null;
  bool get canRender=>ready&&!locked&&(_background!=PersonBackground.image||_image!=null)&&
    (_filters==null||_filters!.containsAll({'scale','pad','fps','tpad','trim','alphamerge','overlay',if(_background==PersonBackground.blur)'gblur'}));
  @override
  void initState(){super.initState();unawaited(_initialize());}

  Future<void> _initialize()async{
    final player=VideoPlayerController.file(widget.source);
    try{
      final available=await PersonMaskBridge.available();
      if(!available)throw Exception('نموذج العزل غير متاح في هذا البناء.');
      final media=await ProExportMedia.probe(widget.source);
      if(!media.hasVideo||media.durationMs<200)throw Exception('الفيديو غير صالح.');
      await player.initialize();
      final size=player.value.size;
      final edge=math.max(size.width,size.height).round().clamp(144,1920).toInt();
      final filters=await EffectsCapabilities.filters();
      final device=await PersonMaskBridge.deviceStatus();
      if(!mounted)return;
      setState((){
        _device=device;
        if(device.preferEconomy)_quality=PersonQuality.economy;
        _available=true;_media=media;_filters=filters;_end=math.min(media.durationMs,PersonIsolationPlan.maxDurationMs);
        _canvas=LayerCanvas.fromAspect(player.value.aspectRatio,maxEdge:edge~/2*2);
      });
    }catch(e){if(mounted)setState(()=>message='تعذر فتح عزل الأشخاص: $e');}
    finally{await player.dispose();if(mounted)setState(()=>_loading=false);}
  }
  String _time(int ms){
    final d=Duration(milliseconds:ms);
    return '${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,'0')}.${(ms%1000).toString().padLeft(3,'0')}';
  }
  Future<void> _range()async{
    if(locked||!ready)return;
    final range=await editTimeRange(context,RangeValues(_start.toDouble(),_end.toDouble()),_media!.durationMs.toDouble());
    if(range==null||!mounted)return;
    final start=range.start.round(),end=range.end.round();
    if(end-start<200||end-start>PersonIsolationPlan.maxDurationMs){
      setState(()=>message='اختر مقطعًا من 0.2 ثانية إلى 10 دقائق.');return;
    }
    setState((){_start=start;_end=end;message='';});
  }
  Future<void> _pick()async{
    if(locked)return;
    setState(()=>_picking=true);
    try{
      final selected=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['jpg','jpeg','png']);
      if(selected==null||!mounted)return;
      final file=await MediaImportService.importPickedFile(pickedFile:selected.files.single,subFolder:'isolation_backgrounds',
        prefix:'person_bg',fallbackExtension:'png');
      if(mounted)setState(()=>_image=file);
    }catch(e){if(mounted)setState(()=>message='تعذر استيراد الصورة: $e');}
    finally{if(mounted)setState(()=>_picking=false);}
  }
  PersonIsolationPlan _plan(bool preview)=>PersonIsolationPlan(source:widget.source.path,sourceMs:_media!.durationMs,canvas:_canvas!,
    hasAudio:_media!.hasAudio,startMs:_start,durationMs:preview?math.min(_end-_start,PersonIsolationPlan.previewMaxMs):_end-_start,
    preview:preview,background:_background,backgroundImage:_image?.path,threshold:_threshold,feather:_feather,blurStrength:_blur,quality:_quality);
  Future<void> _process(bool preview)async{
    if(!canRender)return;
    final plan=_plan(preview);
    await render(preview,(job,report)=>job.isolatePerson(plan,report));
  }
  String _qualityLabel(PersonQuality q)=>switch(q){
    PersonQuality.economy=>'اقتصادي — 10 عينات/ث',
    PersonQuality.balanced=>'متوازن — 15 عينة/ث',
    PersonQuality.detail=>'تفاصيل الحركة — 30 عينة/ث'};
  // The estimate is for raw frames and masks in the largest batch, not total output.
  String _batchEstimate(){
    final c=_canvas!;
    final plan=PersonIsolationPlan(source:widget.source.path,sourceMs:_media!.durationMs,canvas:c,
      hasAudio:_media!.hasAudio,startMs:_start,durationMs:_end-_start,quality:_quality);
    return '${(plan.peakBatchBytes/(1024*1024)).toStringAsFixed(1)} MiB';
  }
  String _label(PersonBackground b)=>switch(b){
    PersonBackground.blur=>'تمويه الخلفية الأصلية',PersonBackground.dark=>'خلفية داكنة',
    PersonBackground.white=>'خلفية بيضاء',PersonBackground.image=>'صورة من الهاتف'};
  Widget _slider(String title,double value,double min,double max,void Function(double) update)=>Column(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('$title: ${(value*100).round()}%'),
      Slider(value:value,min:min,max:max,divisions:((max-min)*100).round(),onChanged:locked?null:(v)=>setState(()=>update(v))),
    ]);

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy&&!_picking,child:Scaffold(
    appBar:AppBar(title:const Text('عزل الأشخاص')),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_loading||_picking)const LinearProgressIndicator(),
      if(ready)...[
        const Text('عزل الشخص عن الخلفية دون شاشة خضراء. المعالجة على الهاتف باستخدام MediaPipe.'),
        const SizedBox(height:16),
        Text('المقطع المحدد',style:Theme.of(context).textTheme.titleLarge),
        Text('${_time(_start)} – ${_time(_end)}  •  ${_time(_end-_start)}'),
        OutlinedButton.icon(onPressed:locked?null:_range,icon:const Icon(Icons.schedule),label:const Text('تحديد بداية ونهاية المقطع')),
        const Text('تُعالَج نسخة من المقطع المحدد فقط (حتى 10 دقائق) في دفعات متتابعة. لا يتغير الفيديو الأصلي.'),
        const Divider(),
        DropdownButtonFormField<PersonQuality>(initialValue:_quality,decoration:const InputDecoration(labelText:'وضع الأداء'),
          items:PersonQuality.values.map((q)=>DropdownMenuItem(value:q,child:Text(_qualityLabel(q)))).toList(),
          onChanged:locked?null:(q){if(q!=null)setState(()=>_quality=q);}),
        if(_device?.preferEconomy==true)const Text('تم اقتراح الوضع الاقتصادي لأن الجهاز محدود الذاكرة أو يعمل بوضع توفير الطاقة.'),
        Text('أقصى حجم خام للإطارات والأقنعة في الدفعة: ${_batchEstimate()}، بخلاف الملفات المضغوطة والنتيجة النهائية.'),
        const Divider(),
        DropdownButtonFormField<PersonBackground>(initialValue:_background,decoration:const InputDecoration(labelText:'الخلفية'),
          items:PersonBackground.values.map((b)=>DropdownMenuItem(value:b,child:Text(_label(b)))).toList(),
          onChanged:locked?null:(b){if(b!=null)setState(()=>_background=b);}),
        if(_background==PersonBackground.image)OutlinedButton.icon(onPressed:locked?null:_pick,icon:const Icon(Icons.image_outlined),
          label:Text(_image==null?'اختيار الصورة':p.basename(_image!.path),overflow:TextOverflow.ellipsis)),
        if(_background==PersonBackground.blur)_slider('قوة التمويه',_blur,.1,1,(v)=>_blur=v),
        _slider('عتبة العزل',_threshold,.25,.75,(v)=>_threshold=v),
        _slider('نعومة الحواف',_feather,.02,.25,(v)=>_feather=v),
        const Text('المعاينة حتى 6 ثوانٍ. قد تتأثر دقة العزل بالإضاءة والحركة السريعة وتفاصيل الشعر.'),
        if(!canRender&&!locked&&_filters!=null&&!_filters!.contains('alphamerge'))
          const Text('مرشح تركيب القناع غير متاح في محرك هذا الجهاز.'),
        OutlinedButton.icon(onPressed:canRender?()=>_process(true):null,icon:const Icon(Icons.play_arrow),label:const Text('معاينة العزل')),
        FilledButton.icon(onPressed:canRender?()=>_process(false):null,icon:const Icon(Icons.person_outline),label:const Text('عزل وتصدير المقطع')),
      ],
      ...renderStatus(),
    ])),
  ));
}
