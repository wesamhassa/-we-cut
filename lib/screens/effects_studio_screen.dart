import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/effects_plan.dart';
import '../services/effects_render_service.dart';
import '../services/pro_export_service.dart';
import 'time_range_dialog.dart';

/// Shared transport for local effect and transition rendering.
abstract class _RenderStudioState<T extends StatefulWidget> extends State<T> {
  EffectsRenderJob? _job;
  bool busy=false, cancelPending=false;
  double progress=0;
  String message='';

  Future<void> render(bool preview, Future<File> Function(EffectsRenderJob,void Function(double)) execute) async {
    if(busy) return;
    final job=EffectsRenderJob();
    _job=job;
    setState((){busy=true;cancelPending=false;progress=0;message=preview?'جاري تجهيز عينة المعاينة…':'جاري تطبيق المؤثرات…';});
    File? file;
    var returned=false;
    try{
      file=await execute(job,(value){if(mounted)setState(()=>progress=value);});
      _job=null;
      if(!mounted)return;
      if(preview){
        await _playPreview(file);
        if(mounted)setState(()=>message='تمت معاينة العينة.');
      }else{
        setState((){busy=false;message='تم إنشاء نسخة معالجة.';});
        returned=true;
        Navigator.pop(context,file);
      }
    }on ProExportCancelled{
      if(mounted)setState(()=>message='أُلغيت المعالجة. الملفات الأصلية محفوظة.');
    }catch(e){
      if(mounted)setState(()=>message='تعذرت المعالجة: $e');
    }finally{
      _job=null;
      if(file!=null&&!returned){try{if(await file.exists())await file.delete();}catch(_){}}
      if(mounted)setState((){busy=false;cancelPending=false;});
    }
  }

  Future<void> _playPreview(File file) async{
    final player=VideoPlayerController.file(file);
    try{
      await player.initialize();
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('معاينة المؤثر'),
        content:ValueListenableBuilder<VideoPlayerValue>(valueListenable:player,builder:(_,value,__)=>Column(
          mainAxisSize:MainAxisSize.min,children:[
            SizedBox(height:220,child:Center(child:AspectRatio(aspectRatio:value.aspectRatio,child:VideoPlayer(player)))),
            VideoProgressIndicator(player,allowScrubbing:true),
            IconButton(tooltip:value.isPlaying?'إيقاف مؤقت':'تشغيل',icon:Icon(value.isPlaying?Icons.pause:Icons.play_arrow),
              onPressed:()async{
                if(value.isPlaying){await player.pause();}
                else{if(value.isCompleted||value.position>=value.duration)await player.seekTo(Duration.zero);await player.play();}
              }),
          ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إغلاق'))],
      ));
    }finally{await player.dispose();}
  }

  Future<void> _cancel()async{
    final job=_job;
    if(job==null||cancelPending)return;
    setState(()=>cancelPending=true);
    try{await job.cancel();}
    catch(_){if(mounted)setState(()=>cancelPending=false);}
  }

  List<Widget> renderStatus()=>[
    if(busy)...[
      LinearProgressIndicator(value:progress),
      Text('${(progress*100).floor()}%'),
      if(_job!=null) OutlinedButton.icon(onPressed:cancelPending?null:_cancel,
        icon:const Icon(Icons.cancel_outlined),label:const Text('إلغاء المعالجة')),
    ],
    if(message.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(message)),
  ];

  @override
  void dispose(){
    final job=_job;
    if(job!=null)unawaited(job.cancel().catchError((Object _){}));
    super.dispose();
  }
}

class EffectsStudioScreen extends StatefulWidget{
  const EffectsStudioScreen({super.key,required this.source,this.selection});
  final File source;
  final RangeValues? selection;
  @override
  State<EffectsStudioScreen> createState()=>_EffectsStudioScreenState();
}

class _EffectsStudioScreenState extends _RenderStudioState<EffectsStudioScreen>{
  final _steps=<VideoEffectStep>[];
  static const _presetsKey='wecut_visual_effect_presets_v1';
  Set<String>? _available;
  int _duration=0,_previewStart=0;
  bool _loading=true;
  @override
  void initState(){super.initState();unawaited(_initialize());}

  Future<void> _initialize()async{
    try{
      final media=await ProExportMedia.probe(widget.source);
      if(!media.hasVideo||media.durationMs<200)throw Exception('الملف لا يحتوي فيديو صالحًا.');
      final filters=await EffectsCapabilities.filters();
      if(!mounted)return;
      setState((){
        _duration=media.durationMs;_available=filters;
        _previewStart=(widget.selection?.start.round()??0).clamp(0,(_duration-200).clamp(0,_duration)).toInt();
      });
    }catch(e){if(mounted)setState(()=>message='تعذر فتح مكتبة المؤثرات: $e');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  bool supported(VideoEffectKind kind)=>_available?.contains(kind.filter)??true;
  bool get canRender=>_duration>0&&_steps.any((s)=>s.strength>0)&&!busy;

  void _add(VideoEffectKind kind){
    if(busy||_steps.length>=8||!supported(kind))return;
    setState(()=>_steps.add(VideoEffectStep(kind)));
  }

  String _time(int ms){
    final d=Duration(milliseconds:ms);
    return '${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,"0")}.${(d.inMilliseconds%1000).toString().padLeft(3,"0")}';
  }

  Future<void> _range(int index)async{
    final step=_steps[index];
    final selection=widget.selection;
    final start=(step.startMs??selection?.start.round()??0).clamp(0,_duration-200).toDouble();
    final end=(step.endMs??selection?.end.round()??_duration).clamp(start+200,_duration).toDouble();
    final range=await editTimeRange(context,RangeValues(start,end),_duration.toDouble());
    if(!mounted||range==null||busy||index>=_steps.length||range.end-range.start<200)return;
    setState((){
      _steps[index]=step.withRange(range.start.round(),range.end.round());
      _previewStart=range.start.round().clamp(0,_duration-200).toInt();
    });
  }

  void _move(int index,int delta){
    final next=index+delta;
    if(busy||next<0||next>=_steps.length)return;
    setState((){final step=_steps.removeAt(index);_steps.insert(next,step);});
  }

  Future<List<EffectPreset>> _presets()async{
    final prefs=await SharedPreferences.getInstance();
    final raw=prefs.getString(_presetsKey);
    if(raw==null)return [];
    final decoded=jsonDecode(raw);
    if(decoded is! List||decoded.length>30)throw const FormatException('Invalid presets');
    return decoded.map(EffectPreset.fromJson).toList();
  }

  Future<void> _savePreset()async{
    if(busy||_steps.isEmpty)return;
    var name='';
    final selected=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('حفظ قالب مؤثرات'),
      content:TextField(maxLength:60,autofocus:true,onChanged:(v)=>name=v,
        decoration:const InputDecoration(labelText:'اسم القالب',helperText:'يحفظ الترتيب والشدة دون نطاقات المصدر')),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:(){if(name.trim().isNotEmpty)Navigator.pop(ctx,name.trim());},child:const Text('حفظ')),
      ],
    ));
    if(!mounted||selected==null)return;
    try{
      final items=await _presets();
      if(items.length>=30||items.any((p)=>p.name==selected))throw Exception('اختر اسمًا جديدًا؛ الحد 30 قالبًا.');
      items.add(EffectPreset(selected,_steps));
      final prefs=await SharedPreferences.getInstance();
      if(!await prefs.setString(_presetsKey,jsonEncode(items.map((p)=>p.toJson()).toList())))throw Exception('تعذر الحفظ');
      if(mounted)setState(()=>message='تم حفظ القالب محليًا.');
    }catch(e){if(mounted)setState(()=>message='تعذر حفظ القالب: $e');}
  }

  Future<void> _loadPreset()async{
    if(busy)return;
    try{
      final items=await _presets();
      if(!mounted)return;
      final selected=await showDialog<EffectPreset>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('استبدال السلسلة بقالب محفوظ'),
        content:SizedBox(width:400,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(items.isEmpty)const Text('لا توجد قوالب محفوظة.'),
          for(final preset in items)ListTile(title:Text(preset.name),subtitle:Text('${preset.steps.length} مؤثرات'),
            onTap:preset.steps.every((s)=>supported(s.kind))?()=>Navigator.pop(ctx,preset):null,
            enabled:preset.steps.every((s)=>supported(s.kind))),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء'))],
      ));
      if(!mounted||selected==null||busy)return;
      setState((){_steps..clear()..addAll(selected.steps);message='تم تحميل القالب.';});
    }catch(e){if(mounted)setState(()=>message='تعذر قراءة القوالب: $e');}
  }

  Future<void> _render(bool preview)async{
    if(!canRender)return;
    final plan=VideoEffectPlan(source:widget.source.path,sourceMs:_duration,steps:_steps,
      previewStartMs:preview?_previewStart:null);
    await render(preview,(job,report)=>job.effects(plan,report));
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy,child:Scaffold(
    appBar:AppBar(title:const Text('مكتبة مؤثرات الفيديو')),
    body:SafeArea(child:_loading?const Center(child:CircularProgressIndicator()):
      ListView(padding:const EdgeInsets.all(16),children:[
        if(_duration>0)...[
          Text(p.basename(widget.source.path),maxLines:2,overflow:TextOverflow.ellipsis,
            style:Theme.of(context).textTheme.titleMedium),
          const SizedBox(height:12),
          for(final category in ['لون','تصحيح','إبداعي'])...[
            Text(category,style:Theme.of(context).textTheme.titleSmall),
            Wrap(spacing:8,runSpacing:4,children:[
              for(final kind in VideoEffectKind.values.where((k)=>k.category==category))
                ActionChip(label:Text(kind.label),avatar:Icon(supported(kind)?Icons.add:Icons.block,size:16),
                  onPressed:busy||_steps.length>=8||!supported(kind)?null:()=>_add(kind)),
            ]),
            const SizedBox(height:10),
          ],
          if(_available==null)const Text('تعذر استعلام المرشحات؛ يتم التحقق أثناء المعالجة.',style:TextStyle(fontSize:12)),
          const Divider(),
          Row(children:[Expanded(child:Text('المؤثرات المضافة (${_steps.length}/8)',style:Theme.of(context).textTheme.titleMedium)),
            TextButton(onPressed:busy||_steps.isEmpty?null:()=>setState(_steps.clear),child:const Text('مسح الكل')),
          ]),
          Wrap(spacing:8,children:[
            TextButton.icon(onPressed:busy||_steps.isEmpty?null:_savePreset,icon:const Icon(Icons.bookmark_add_outlined),label:const Text('حفظ قالب')),
            TextButton.icon(onPressed:busy?null:_loadPreset,icon:const Icon(Icons.folder_open_outlined),label:const Text('قوالبي')),
          ]),
          if(_steps.isEmpty)const Text('اختر مؤثرًا من المكتبة.'),
          for(var i=0;i<_steps.length;i++)Card(key:ValueKey('effect_$i'),child:Padding(padding:const EdgeInsets.all(12),
            child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Row(children:[
                Expanded(child:Text(_steps[i].kind.label,style:const TextStyle(fontWeight:FontWeight.bold))),
                IconButton(tooltip:'لأعلى',onPressed:busy||i==0?null:()=>_move(i,-1),icon:const Icon(Icons.arrow_upward)),
                IconButton(tooltip:'لأسفل',onPressed:busy||i==_steps.length-1?null:()=>_move(i,1),icon:const Icon(Icons.arrow_downward)),
                IconButton(tooltip:'حذف المؤثر',onPressed:busy?null:()=>setState(()=>_steps.removeAt(i)),icon:const Icon(Icons.close)),
              ]),
              Text('الشدة: ${_steps[i].strength}%'),
              Slider(value:_steps[i].strength.toDouble(),max:100,divisions:20,
                onChanged:busy?null:(v)=>setState(()=>_steps[i]=_steps[i].withStrength(v.round()))),
              Text(_steps[i].startMs==null?'النطاق: كامل الفيديو':
                '${_time(_steps[i].startMs!)} — ${_time(_steps[i].endMs!)}'),
              Wrap(children:[
                TextButton(onPressed:busy?null:()=>_range(i),child:const Text('تحديد نطاق')),
                if(_steps[i].startMs!=null)TextButton(onPressed:busy?null:()=>setState(()=>_steps[i]=_steps[i].withRange(null,null)),
                  child:const Text('كامل الفيديو')),
              ]),
            ]))),
          if(_duration>200)...[
            Text('بداية عينة المعاينة: ${_time(_previewStart)} (حتى 8 ثوانٍ)'),
            Slider(value:_previewStart.toDouble(),max:(_duration-200).toDouble(),
              onChanged:busy?null:(v)=>setState(()=>_previewStart=v.round())),
          ],
          OutlinedButton.icon(onPressed:canRender?()=>_render(true):null,icon:const Icon(Icons.preview_outlined),label:const Text('معاينة العينة')),
          FilledButton.icon(onPressed:canRender?()=>_render(false):null,icon:const Icon(Icons.check),label:const Text('تطبيق وإنشاء نسخة')),
          const Text('تُطبّق المؤثرات حسب ترتيبها. المعاينة منخفضة الدقة؛ النسخة الناتجة لا تستبدل المصدر.',style:TextStyle(fontSize:12)),
        ],
        ...renderStatus(),
      ])),
  ));
}

class TransitionStudioScreen extends StatefulWidget{
  const TransitionStudioScreen({super.key,required this.sources});
  final List<File> sources;
  @override
  State<TransitionStudioScreen> createState()=>_TransitionStudioScreenState();
}

class _TransitionStudioScreenState extends _RenderStudioState<TransitionStudioScreen>{
  final _clips=<TransitionClip>[];
  final _specs=<TransitionSpec>[];
  Set<String>? _available;
  bool _loading=true;
  String _aspect='landscape';
  @override
  void initState(){super.initState();unawaited(_initialize());}
  Future<void> _initialize()async{
    try{
      if(widget.sources.length<2||widget.sources.length>TransitionPlan.maxClips){
        throw Exception('اختر من مقطعين إلى ${TransitionPlan.maxClips} مقاطع.');
      }
      final clips=<TransitionClip>[];
      for(final file in widget.sources){
        final media=await ProExportMedia.probe(file);
        if(!media.hasVideo||media.durationMs<200)throw Exception('مقطع غير صالح: ${p.basename(file.path)}');
        clips.add(TransitionClip.fromMs(file.path,media.durationMs,media.hasAudio));
      }
      final filters=await EffectsCapabilities.filters();
      if(!mounted)return;
      setState((){
        _clips.addAll(clips);_available=filters;
        for(var i=0;i<clips.length-1;i++){
          final canFade=supported(TransitionKind.fade)&&clips[i].frames>=40&&clips[i+1].frames>=40;
          _specs.add(TransitionSpec(canFade?TransitionKind.fade:TransitionKind.cut));
        }
      });
    }catch(e){if(mounted)setState(()=>message='تعذر إعداد الانتقالات: $e');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  bool supported(TransitionKind kind)=>kind==TransitionKind.cut?true:
    (_available==null||(_available!.contains('xfade')&&_available!.contains('acrossfade')));
  TransitionPlan get _plan=>TransitionPlan(clips:_clips,transitions:_specs,
    width:_aspect=='portrait'?720:_aspect=='square'?720:1280,
    height:_aspect=='portrait'?1280:720);
  String? get _invalid{
    if(_clips.isEmpty)return 'لا توجد مقاطع جاهزة';
    try{_plan.validate();return null;}on FormatException catch(e){
      return 'عدّل مدة الانتقال حتى لا تتجاوز المقاطع أو تتداخل: ${e.message}';
    }
  }
  String _time(int ms)=>'${(ms/1000).toStringAsFixed(2)} ث';
  Future<void> _render(int? boundary)async{
    if(busy||_invalid!=null)return;
    final plan=boundary==null?_plan:_plan.previewAt(boundary);
    await render(boundary!=null,(job,report)=>job.transitions(plan,preview:boundary!=null,progress:report));
  }
  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy,child:Scaffold(
    appBar:AppBar(title:const Text('الانتقالات الاحترافية')),
    body:SafeArea(child:_loading?const Center(child:CircularProgressIndicator()):
      ListView(padding:const EdgeInsets.all(16),children:[
        if(_clips.isNotEmpty)...[
          DropdownButtonFormField<String>(value:_aspect,isExpanded:true,
            decoration:const InputDecoration(labelText:'مقاس الناتج',border:OutlineInputBorder()),
            items:const[
              DropdownMenuItem(value:'landscape',child:Text('أفقي 1280 × 720')),
              DropdownMenuItem(value:'portrait',child:Text('رأسي 720 × 1280')),
              DropdownMenuItem(value:'square',child:Text('مربع 720 × 720')),
            ],onChanged:busy?null:(v){if(v!=null)setState(()=>_aspect=v);}),
          const SizedBox(height:12),
          for(var i=0;i<_clips.length;i++)...[
            ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.movie_outlined),
              title:Text(p.basename(_clips[i].source),maxLines:1,overflow:TextOverflow.ellipsis),
              subtitle:Text('${_time((_clips[i].frames*1000/30).round())} • ${_clips[i].hasAudio?"صوت أصلي":"بدون صوت"}')),
            if(i<_specs.length)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
              crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                DropdownButtonFormField<TransitionKind>(value:_specs[i].kind,isExpanded:true,
                  decoration:InputDecoration(labelText:'الانتقال ${i+1}'),
                  items:TransitionKind.values.where(supported).map((k)=>DropdownMenuItem(value:k,child:Text(k.label))).toList(),
                  onChanged:busy?null:(v){if(v!=null)setState(()=>_specs[i]=TransitionSpec(v,durationMs:_specs[i].durationMs));}),
                if(_specs[i].kind!=TransitionKind.cut)...[
                  Text('المدة: ${_time(_specs[i].durationMs)}'),
                  Slider(value:_specs[i].durationMs.toDouble(),min:200,max:2000,divisions:18,
                    onChanged:busy?null:(v)=>setState(()=>_specs[i]=TransitionSpec(_specs[i].kind,durationMs:v.round()))),
                ],
                TextButton.icon(onPressed:busy||_invalid!=null?null:()=>_render(i),icon:const Icon(Icons.preview_outlined),
                  label:const Text('معاينة هذا الانتقال')),
              ]))),
          ],
          const Divider(),
          Text('مدة الناتج المتوقعة: ${_time(_plan.durationMs)}'),
          if(_invalid!=null)Text(_invalid!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
          FilledButton.icon(onPressed:busy||_invalid!=null?null:()=>_render(null),
            icon:const Icon(Icons.merge_type),label:const Text('دمج مع الانتقالات')),
          const Text('توحيد المقاسات ومعدل الإطارات وإضافة صمت للمقاطع بلا صوت. يتداخل الصوت تدريجيًا أثناء الانتقال.',style:TextStyle(fontSize:12)),
        ],
        ...renderStatus(),
      ])),
  ));
}
