import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'effects_plan.dart';
import 'layer_render_plan.dart';
import 'smart_edit_plan.dart';
import 'motion_tracker.dart';
import 'pro_export_service.dart';
import 'person_isolation_plan.dart';
import 'person_mask_bridge.dart';
import 'person_checkpoint_store.dart';
import 'multitrack_timeline.dart';
import 'timeline_title_renderer.dart';
import 'timeline_preview_cache.dart';
import 'timeline_audio_processing.dart';
import 'render_performance_policy.dart';

/// Optional capability probe. Null means this native build did not report its
/// filters; actual execution still validates the outcome and reports errors.
class EffectsCapabilities {
  static Future<Set<String>?>? _cached;
  static Future<Set<String>?> filters() => _cached ??= _read();
  static Future<Set<String>?> _read() async {
    try {
      final session = await FFmpegKit.executeWithArguments(['-hide_banner','-filters']);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) return null;
      final log = await session.getLogsAsString() ?? '';
      final found = RegExp(r'^\s*[TSC.]{3}\s+(\w+)\s+', multiLine:true)
          .allMatches(log).map((m)=>m.group(1)!).toSet();
      return found.isEmpty ? null : found;
    } catch (_) { return null; }
  }
}

/// Preview-only storage is private and can be cleared independently of projects.
class TimelinePreviewStorage {
  static Future<TimelinePreviewCache> cache({RenderPerformancePolicy? policy})async=>TimelinePreviewCache(
    Directory(p.join((await getTemporaryDirectory()).path,'wecut_timeline_preview_v1')),
    maxBytes:policy?.cacheBytes??192*mib,maxEntries:policy?.cacheEntries??48);
  static Future<void> clear()async{
    final session=await (await cache()).open();
    try{await session.clear();}finally{await session.close();}
  }
}

/// One renderer per operation; only the renderer's own session is cancelled.
class EffectsRenderJob {
  int? _sessionId;
  String? _maskJobId;
  bool _cancelled=false, _started=false, _finished=false;

  void _cancelResourceSession(RenderResourceException _) {
    final id=_sessionId;
    if(id!=null)unawaited(FFmpegKit.cancel(id).catchError((Object _){}));
  }

  Future<void> cancel() async {
    if (_finished) return;
    _cancelled=true;
    final id=_sessionId;
    if(id!=null) await FFmpegKit.cancel(id);
    final maskId=_maskJobId;
    if(maskId!=null) await PersonMaskBridge.cancel(maskId);
  }

  Future<File> effects(VideoEffectPlan plan, void Function(double) progress) {
    plan.validate();
    return _render(plan.arguments,plan.durationMs,plan.previewStartMs!=null,progress);
  }

  Future<File> timeline(TimelineRenderPlan plan,void Function(double) progress,
      {bool useProxies=false,void Function(String)? notice}) async {
    plan.validate();
    if(_started||_sessionId!=null)throw StateError('Renderer already active');
    PersonDeviceStatus? status;
    try{status=await PersonMaskBridge.deviceStatus();}catch(_){}
    final block=RenderPerformancePolicy.blocked(status);
    if(block!=null)throw block;
    final policy=RenderPerformancePolicy.fromStatus(status);
    final encoderThreads=policy.encoderThreads;
    if(_cancelled)throw const ProExportCancelled();
    final identity=await TimelinePreviewIdentity.capture(plan.project);
    if(!plan.preview)notice?.call(policy.economy?'معالجة اقتصادية دون تغيير دقة التصدير.':'معالجة متوازنة دون تغيير دقة التصدير.');
    if(!plan.preview){
      TimelineLoudnessMeasurement? measurement;
      if(plan.needsLoudnessAnalysis){
        notice?.call('جاري قياس مستوى الصوت للمشروع كاملًا…');
        final analysis=await _personStage(plan.loudnessAnalysisArguments(),plan.durationMs,(v)=>progress(.25*v),'تعذر قياس مستوى الصوت.');
        measurement=TimelineLoudnessMeasurement.fromLog(await analysis.getLogsAsString()??'');
        await identity.verify();
        if(_cancelled)throw const ProExportCancelled();
        notice?.call(measurement.unmeasurable?'المزيج صامت أو دون حد القياس؛ سيُحفظ دون رفع اصطناعي.':
          'القياس: ${measurement.integrated.toStringAsFixed(1)} LUFS · الهدف ${plan.project.master.target.lufs} LUFS');
      }
      final part=plan.needsLoudnessAnalysis ? .25 : 0.0;
      final result=await _timelineRender(plan,(v)=>progress(part+(1-part)*v),const {},measurement:measurement,encoderThreads:encoderThreads);
      try{await identity.verify();return result;}
      catch(_){try{await result.delete();}catch(_){}rethrow;}
    }
    if(policy.cacheBytes==0){
      notice?.call('المساحة منخفضة: معاينة مباشرة دون ذاكرة مؤقتة.');
      return _timelineRender(plan,progress,const {},encoderThreads:encoderThreads);
    }
    TimelinePreviewCacheSession? cache;
    try{cache=await (await TimelinePreviewStorage.cache(policy:policy)).open();}catch(_){}
    if(cache==null){
      notice?.call('الذاكرة المؤقتة غير متاحة: معاينة مباشرة.');
      return _timelineRender(plan,progress,const {},encoderThreads:encoderThreads);
    }
    File? result;
    try{
      final key=identity.compositeKey(plan,useProxies:useProxies);
      final hit=await cache.lookup(key);
      await identity.verify();
      if(_cancelled)throw const ProExportCancelled();
      if(hit!=null){
        // RenderStudioState deletes the playback copy, not the cache entry.
        final temp=await getTemporaryDirectory();
        result=await hit.copy(p.join(temp.path,'wecut_preview_play_${DateTime.now().microsecondsSinceEpoch}.mp4'));
        await identity.verify();
        if(_cancelled)throw const ProExportCancelled();
        _started=true;_finished=true;progress(1);
        notice?.call('أُعيد استخدام المعاينة المحفوظة دون إعادة التصيير.');
        return result;
      }
      final proxies=<String,String>{};
      final requests=useProxies?plan.proxyRequests:<TimelineProxyRequest>[];
      var hits=0,created=0,fallbacks=0,last=0.0;
      void report(double v){if(!_cancelled&&v>=last){last=v;progress(v);}}
      final prep=requests.isEmpty?0.0:.45;
      for(var i=0;i<requests.length;i++){
        if(_cancelled)throw const ProExportCancelled();
        final r=requests[i],proxyKey=identity.proxyKey(r);
        File? file=await cache.lookup(proxyKey);
        if(file!=null){hits++;}
        else{
          try{
            await identity.verify();
            await _personStage(r.arguments(cache.part(proxyKey).path,encoderThreads:encoderThreads),r.durationMs,
              (v)=>report(prep*(i+v)/requests.length),'تعذر إنشاء النسخة الخفيفة.');
            final media=await ProExportMedia.probe(cache.part(proxyKey));
            if(!media.hasVideo||media.hasAudio||(media.durationMs-r.durationMs).abs()>70){
              throw const FormatException('Invalid proxy duration or streams');
            }
            await identity.verify();
            if(_cancelled)throw const ProExportCancelled();
            file=await cache.publish(proxyKey);created++;
          }catch(e){
            try{await cache.abort(proxyKey);}catch(_){}
            if(_cancelled||e is ProExportCancelled)throw const ProExportCancelled();
            if(e is RenderResourceException)rethrow;
            // Recheck source before falling back, never cache changed media.
            await identity.verify();fallbacks++;
          }
        }
        if(file!=null)proxies[r.key]=file.path;
        report(prep*(i+1)/requests.length);
      }
      await identity.verify();
      notice?.call(requests.isEmpty?'معاينة مباشرة من الملفات الأصلية.':
        'نسخ خفيفة: $hits محفوظة، $created جديدة، $fallbacks من الأصل.');
      result=await _timelineRender(plan,(v)=>report(prep+(1-prep)*v),proxies,encoderThreads:encoderThreads);
      cache.releasePins();
      await identity.verify();
      try{
        await result.copy(cache.part(key).path);
        await cache.publish(key);
      }catch(_){try{await cache.abort(key);}catch(_){}}
      return result;
    }catch(_){
      if(result!=null){try{if(await result.exists())await result.delete();}catch(_){}}
      rethrow;
    }finally{try{await cache.close();}catch(_){}}
  }

  Future<File> _timelineRender(TimelineRenderPlan plan,void Function(double) progress,Map<String,String> proxies,{TimelineLoudnessMeasurement? measurement,int encoderThreads=2}) async {
    Directory? temp;
    try{
      final images=<String,String>{};
      if(plan.visibleTitles.isNotEmpty){
        temp=await (await getTemporaryDirectory()).createTemp('wecut_timeline_titles_');
        var index=0;
        for(final title in plan.visibleTitles){
          if(_cancelled)throw const ProExportCancelled();
          final file=File(p.join(temp.path,'title_${index++}.png'));
          await TimelineTitleRenderer.write(title,file);
          images[title.id]=file.path;
        }
      }
      return await _render((output)=>plan.arguments(output,titleImages:images,proxies:proxies,measurement:measurement,encoderThreads:encoderThreads),plan.durationMs,plan.preview,progress,expectAudio:true,checkDuration:true);
    }finally{if(temp!=null){try{await temp.delete(recursive:true);}catch(_){}}}
  }

  Future<File> layers(LayerRenderPlan plan, void Function(double) progress) {
    plan.validate();
    return _render(plan.arguments,plan.durationMs,plan.previewStartMs!=null,progress,expectAudio:plan.hasOutputAudio,checkDuration:true);
  }

  Future<MotionTrack> analyzeMotion(File source,TrackRegion region,int durationMs,void Function(double) progress) async {
    if(_started||_sessionId!=null)throw StateError('Renderer already active');
    if(_cancelled)throw const ProExportCancelled();
    region.validate();
    final dir=await getTemporaryDirectory();
    final raw=File(p.join(dir.path,'wecut_track_${DateTime.now().microsecondsSinceEpoch}.raw'));
    final limit=durationMs.clamp(200,30000).toInt();
    try{
      if(_cancelled)throw const ProExportCancelled();
      final completed=Completer<FFmpegSession>();
      final session=await FFmpegKit.executeWithArgumentsAsync(
        MotionTracker.extractionArguments(source.path,raw.path,limit),
        (session){if(!completed.isCompleted)completed.complete(session);},null,(stats){
          if(!_cancelled)progress((stats.getTime()/limit).clamp(0.0,.9).toDouble());
        });
      _sessionId=session.getSessionId();
      if(_cancelled&&!completed.isCompleted){try{await FFmpegKit.cancel(_sessionId!);}catch(_){}}
      final result=await completed.future;
      _sessionId=null;
      if(_cancelled)throw const ProExportCancelled();
      if(!ReturnCode.isSuccess(await result.getReturnCode()))throw Exception('تعذر استخراج إطارات التتبع.');
      final bytes=await raw.readAsBytes();
      final track=await Isolate.run(()=>MotionTracker.analyze(bytes,region,limit));
      if(_cancelled)throw const ProExportCancelled();
      progress(1);
      return track;
    }finally{
      _sessionId=null;
      try{if(await raw.exists())await raw.delete();}catch(_){}
    }
  }

  Future<FFmpegSession> _personStage(List<String> arguments,int stageMs,void Function(double) progress,String failure) async {
    if(_cancelled)throw const ProExportCancelled();
    final guard=RenderResourceGuard(PersonMaskBridge.deviceStatus);
    try{
      await guard.start(onBlocked:_cancelResourceSession);
      if(_cancelled)throw const ProExportCancelled();
      final completed=Completer<FFmpegSession>();
      final session=await FFmpegKit.executeWithArgumentsAsync(arguments,
        (session){if(!completed.isCompleted)completed.complete(session);},null,(stats){
          if(!_cancelled&&guard.failure==null)progress((stats.getTime()/stageMs).clamp(0.0,.99).toDouble());
        });
      _sessionId=session.getSessionId();
      if((_cancelled||guard.failure!=null)&&!completed.isCompleted){try{await FFmpegKit.cancel(_sessionId!);}catch(_){}}
      final result=await completed.future;
      _sessionId=null;guard.check();
      if(_cancelled)throw const ProExportCancelled();
      if(!ReturnCode.isSuccess(await result.getReturnCode())){
        final log=await result.getLogsAsString()??'';
        throw Exception('$failure ${log.length>400?log.substring(log.length-400):log}');
      }
      progress(1);
      return result;
    }finally{guard.close();_sessionId=null;}
  }

  Future<void> _checkPersonResources(int needed)async{
    if(_cancelled)throw const ProExportCancelled();
    final status=await PersonMaskBridge.deviceStatus();
    if(_cancelled)throw const ProExportCancelled();
    if(status.thermalCritical)throw Exception('حرارة الجهاز مرتفعة جدًا. اترك الجهاز يبرد قبل استئناف المعالجة.');
    if(status.availableBytes<needed)throw Exception('المساحة الحرة غير كافية للمعالجة. حرّر مساحة أو اختر الوضع الاقتصادي.');
  }

  Future<File> isolatePerson(PersonIsolationPlan plan,void Function(double) progress,{String? expectedCheckpointId}) async {
    if(_started||_sessionId!=null||_maskJobId!=null)throw StateError('Renderer already active');
    plan.validate();
    if(_cancelled)throw const ProExportCancelled();
    final cache=await getTemporaryDirectory();
    final dir=await cache.createTemp('wecut_person_');
    final raw=File(p.join(dir.path,'frames.rgb')),mask=File(p.join(dir.path,'mask.gray'));
    PersonCheckpointLease? checkpoint;
    var finished=false;
    const reserve=48*1024*1024;
    var lastProgress=0.0;
    void report(double v){
      if(!_cancelled&&v>=lastProgress){lastProgress=v;progress(v);}
    }
    try {
      if(!plan.preview){
        final docs=await getApplicationDocumentsDirectory();
        checkpoint=await PersonCheckpointStore(Directory(p.join(docs.path,'WE_CUT','recovery','person_jobs'))).open(plan,expectedId:expectedCheckpointId);
      }
      final manifest=checkpoint?.manifest??File(p.join(dir.path,'masks.ffconcat'));
      for(final batch in plan.batches){
        if(_cancelled)throw const ProExportCancelled();
        if(checkpoint!=null){
          await checkpoint.verifySources();
          if(batch.index<checkpoint.completed){
            report(.75*(batch.offsetMs+batch.durationMs)/plan.durationMs);
            continue;
          }
        }
        // Archives from earlier batches are already included in the free-space reading.
        await _checkPersonResources(plan.rawBytesFor(batch)+plan.maskBytesFor(batch)*2+reserve);
        final before=.75*batch.offsetMs/plan.durationMs;
        final weight=.75*batch.durationMs/plan.durationMs;
        void stage(double v)=>report(before+weight*v);
        await _personStage(plan.extractionArguments(raw.path,batch:batch),batch.durationMs,(v)=>stage(v*.15),'تعذر تجهيز إطارات دفعة العزل.');
        if(!await raw.exists()||await raw.length()!=plan.rawBytesFor(batch)){
          throw Exception('عدد إطارات الدفعة غير مطابق للمدة.');
        }
        final id='${dir.path.split(Platform.pathSeparator).last}_${batch.index}';
        _maskJobId=id;
        try{
          final frames=await PersonMaskBridge.segment(id,raw.path,mask.path,plan,(v){
            if(!_cancelled)stage(.15+v*.75);
          });
          if(frames!=batch.frames(plan.maskFps)||!await mask.exists()||await mask.length()!=plan.maskBytesFor(batch)){
            throw Exception('قناع الدفعة غير مكتمل.');
          }
        }catch(_){if(_cancelled)throw const ProExportCancelled();rethrow;}
        finally{_maskJobId=null;}
        if(_cancelled)throw const ProExportCancelled();
        await raw.delete();
        final archive=checkpoint?.temporaryArchive(batch)??File(p.join(dir.path,batch.fileName));
        await _personStage(plan.maskCompressionArguments(batch,mask.path,archive.path),batch.durationMs,
          (v)=>stage(.90+v*.10),'تعذر ضغط قناع الدفعة.');
        if(!await archive.exists()||await archive.length()==0)throw Exception('ملف قناع فارغ.');
        final media=await ProExportMedia.probe(archive);
        final expected=(batch.frames(plan.maskFps)*1000/plan.maskFps).round();
        if(!media.hasVideo||media.hasAudio||(media.durationMs-expected).abs()>100)throw Exception('مدة قناع الدفعة غير مطابقة.');
        await mask.delete();
        if(checkpoint!=null)await checkpoint.commit(batch);
        stage(1);
      }
      await _checkPersonResources(reserve);
      if(checkpoint!=null){await checkpoint.writeManifest();}
      else{await manifest.writeAsString(plan.maskManifest(),flush:true);}
      if(_cancelled)throw const ProExportCancelled();
      final output=await _render((output)=>plan.arguments(manifest.path,output,compressed:true),plan.durationMs,plan.preview,
        (v)=>report(.75+v*.25),expectAudio:plan.hasAudio,checkDuration:true);
      finished=true;
      return output;
    }finally{
      _sessionId=null;
      _maskJobId=null;
      try{await checkpoint?.close(finished:finished);}catch(_){}
      try{await dir.delete(recursive:true);}catch(_){}
    }
  }

  Future<File> smart(SmartEditPlan plan,void Function(double) progress){
    plan.validate();
    return _render(plan.arguments,plan.durationMs,plan.previewStartMs!=null,progress,expectAudio:plan.hasAudio,checkDuration:true);
  }

  Future<File> transitions(TransitionPlan plan, {required bool preview, required void Function(double) progress}) {
    plan.validate();
    return _render(plan.arguments,plan.durationMs,preview,progress, expectAudio:true, checkDuration:true);
  }

  Future<File> _render(List<String> Function(String) arguments,int durationMs,bool preview,
      void Function(double) progress,{bool expectAudio=false,bool checkDuration=false}) async {
    if(_started) throw StateError('Renderer already used');
    _started=true;
    File? output;
    final guard=RenderResourceGuard(PersonMaskBridge.deviceStatus);
    try {
      await guard.start(onBlocked:_cancelResourceSession);
      if(_cancelled) throw const ProExportCancelled();
      final docs=await getApplicationDocumentsDirectory();
      final dir=Directory(p.join(docs.path,'WE_CUT',preview?'preview':'exports'));
      await dir.create(recursive:true);
      if(_cancelled) throw const ProExportCancelled();
      output=File(p.join(dir.path,'${preview?"fx_preview":"fx_render"}_${DateTime.now().microsecondsSinceEpoch}.mp4'));
      final completed=Completer<FFmpegSession>();
      var last=0.0;
      final session=await FFmpegKit.executeWithArgumentsAsync(arguments(output.path),
        (session){if(!completed.isCompleted) completed.complete(session);},null,(stats){
          if(_cancelled||_finished||guard.failure!=null) return;
          final fraction=(stats.getTime()/durationMs).clamp(0.0,0.99).toDouble();
          if(fraction>last){last=fraction;progress(fraction);}
        });
      _sessionId=session.getSessionId();
      if((_cancelled||guard.failure!=null)&&!completed.isCompleted){
        try{await FFmpegKit.cancel(_sessionId!);}catch(_){}
      }
      final done=await completed.future;
      _sessionId=null;guard.check();
      final code=await done.getReturnCode();
      if(_cancelled||ReturnCode.isCancel(code)) throw const ProExportCancelled();
      if(!ReturnCode.isSuccess(code)){
        final log=await done.getLogsAsString()??'';
        throw Exception('تعذر معالجة المؤثر: ${log.length>600?log.substring(log.length-600):log}');
      }
      final result=await ProExportMedia.probe(output);
      if(!result.hasVideo||(expectAudio&&!result.hasAudio)||
          (checkDuration&&(result.durationMs-durationMs).abs()>250)){
        throw Exception('الملف الناتج غير صالح أو مدته لا تطابق المشروع.');
      }
      guard.check();
      if(_cancelled) throw const ProExportCancelled();
      _finished=true;
      progress(1);
      return output;
    }catch(_){
      if(output!=null){try{if(await output.exists())await output.delete();}catch(_){}}
      rethrow;
    }finally{
      guard.close();
      _finished=true;
      _sessionId=null;
    }
  }
}
