import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/person_checkpoint_store.dart';
import '../services/studio_draft_store.dart';
import 'layer_studio_screen.dart';
import 'person_isolation_screen.dart';
import 'smart_studio_screen.dart';
import 'timeline_studio_screen.dart';

class RecoveryLibraryScreen extends StatefulWidget {
  const RecoveryLibraryScreen({super.key});
  @override
  State<RecoveryLibraryScreen> createState()=>_RecoveryLibraryState();
}

class _RecoveryLibraryState extends State<RecoveryLibraryScreen>{
  StudioDraftStore? _draftStore;
  PersonCheckpointStore? _jobStore;
  List<StudioDraft> _drafts=[];
  List<PersonCheckpointInfo> _jobs=[];
  bool _loading=true;
  int _unreadable=0;
  String? _error;
  @override
  void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(mounted)setState((){_loading=true;_error=null;});
    try{
      final docs=await getApplicationDocumentsDirectory();
      final root=p.join(docs.path,'WE_CUT','recovery');
      final drafts=StudioDraftStore(Directory(p.join(root,'drafts')));
      final jobs=PersonCheckpointStore(Directory(p.join(root,'person_jobs')));
      final dl=await drafts.list(),jl=await jobs.list();
      if(mounted)setState((){_draftStore=drafts;_jobStore=jobs;_drafts=dl.drafts;_jobs=jl.jobs;_unreadable=dl.unreadable+jl.unreadable;});
    }catch(e){if(mounted)setState(()=>_error='تعذر قراءة مركز الاستعادة: $e');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  String _kind(StudioDraftKind kind)=>switch(kind){
    StudioDraftKind.layers=>'الطبقات والنصوص',StudioDraftKind.smart=>'المونتاج الذكي',StudioDraftKind.person=>'عزل الأشخاص',StudioDraftKind.timeline=>'الخط الزمني'};
  String _date(DateTime d){
    final t=d.toLocal();
    return '${t.year}-${t.month.toString().padLeft(2,'0')}-${t.day.toString().padLeft(2,'0')}  ${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}';
  }
  Future<void> _openDraft(StudioDraft draft)async{
    if(!await draft.filesAvailable()){
      if(mounted)setState(()=>_error='بعض ملفات هذه المسودة مفقودة أو تغيرت. لم تُستبدل المسودة.');
      return;
    }
    if(!mounted)return;
    final source=File(draft.source.path);
    final Widget screen=switch(draft.kind){
      StudioDraftKind.layers=>LayerStudioScreen(source:source),
      StudioDraftKind.smart=>SmartStudioScreen(source:source),
      StudioDraftKind.person=>PersonIsolationScreen(source:source),
      StudioDraftKind.timeline=>TimelineStudioScreen(source:source)};
    final output=await Navigator.push<File>(context,MaterialPageRoute(builder:(_)=>screen));
    if(!mounted)return;
    if(output!=null){Navigator.pop(context,output);}else{await _load();}
  }
  Future<void> _openJob(PersonCheckpointInfo job)async{
    if(!await File(job.plan.source).exists()){
      if(mounted)setState(()=>_error='الفيديو الأصلي لهذه المهمة غير موجود.');
      return;
    }
    if(!mounted)return;
    final output=await Navigator.push<File>(context,MaterialPageRoute(builder:(_)=>
      PersonIsolationScreen(source:File(job.plan.source),initialPlan:job.plan,expectedCheckpointId:job.id)));
    if(!mounted)return;
    if(output!=null){Navigator.pop(context,output);}else{await _load();}
  }
  Future<void> _remove(String title,Future<void> Function() action)async{
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:const Text('سيُحذف سجل الاستعادة فقط أو أقنعة المهمة المحفوظة. لن يُحذف الفيديو الأصلي أو ملفات الوسائط.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
    if(yes!=true||!mounted)return;
    try{await action();await _load();}
    catch(e){if(mounted)setState(()=>_error='تعذر حذف سجل الاستعادة: $e');}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('مركز الاستعادة'),actions:[IconButton(onPressed:_loading?null:_load,tooltip:'تحديث',icon:const Icon(Icons.refresh))]),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_loading)const LinearProgressIndicator(),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_unreadable>0)Text('سجلات غير قابلة للقراءة: $_unreadable. لم يتم حذفها تلقائيًا.'),
      Text('المهام القابلة للاستئناف',style:Theme.of(context).textTheme.titleLarge),
      if(!_loading&&_jobs.isEmpty)const Text('لا توجد دفعات محفوظة للاستئناف.'),
      for(final job in _jobs)Card(child:ListTile(
        leading:const Icon(Icons.restore),title:Text(p.basename(job.plan.source),maxLines:1,overflow:TextOverflow.ellipsis),
        subtitle:Text('دفعات مسجلة: ${job.completed}/${job.plan.batches.length} • ${(job.bytes/(1024*1024)).toStringAsFixed(1)} MiB\n${_date(job.updatedAt)}'),
        onTap:_loading?null:()=>_openJob(job),
        trailing:IconButton(tooltip:'حذف نقطة الاستئناف',icon:const Icon(Icons.delete_outline),onPressed:_loading?null:()=>_remove('حذف نقطة الاستئناف؟',()=>_jobStore!.discard(job.id))))),
      const Divider(),
      Text('مسودات التحرير',style:Theme.of(context).textTheme.titleLarge),
      if(!_loading&&_drafts.isEmpty)const Text('لا توجد مسودات محفوظة.'),
      for(final d in _drafts)Card(child:ListTile(
        leading:const Icon(Icons.folder_open),title:Text(_kind(d.kind)),
        subtitle:Text('${p.basename(d.source.path)}\n${_date(d.updatedAt)}',maxLines:2,overflow:TextOverflow.ellipsis),
        onTap:_loading?null:()=>_openDraft(d),
        trailing:IconButton(tooltip:'حذف المسودة',icon:const Icon(Icons.delete_outline),onPressed:_loading?null:()=>_remove('حذف المسودة؟',()=>_draftStore!.delete(d.id))))),
    ])),
  );
}
