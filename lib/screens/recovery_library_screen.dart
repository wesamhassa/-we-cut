import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../services/timeline_project_package.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/person_checkpoint_store.dart';
import '../services/studio_draft_store.dart';
import 'layer_studio_screen.dart';
import 'person_isolation_screen.dart';
import 'smart_studio_screen.dart';
import 'timeline_studio_screen.dart';

class RecoveryLibraryScreen extends StatefulWidget {
  const RecoveryLibraryScreen({super.key,this.standalone=false});
  final bool standalone;
  @override
  State<RecoveryLibraryScreen> createState()=>_RecoveryLibraryState();
}

class _RecoveryLibraryState extends State<RecoveryLibraryScreen>{
  StudioDraftStore? _draftStore;
  PersonCheckpointStore? _jobStore;
  List<StudioDraft> _drafts=[];
  List<PersonCheckpointInfo> _jobs=[];
  bool _loading=true,_working=false;
  double? _progress;
  String _query='';
  bool get _locked=>_loading||_working;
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
    if(output!=null&&!widget.standalone){Navigator.pop(context,output);}else{if(output!=null)await _shareResult(output);await _load();}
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
    if(output!=null&&!widget.standalone){Navigator.pop(context,output);}else{if(output!=null)await _shareResult(output);await _load();}
  }
  Future<void> _shareResult(File result)async{
    try{await Share.shareXFiles([XFile(result.path)],text:'فيديو WE CUT');}
    catch(e){if(mounted)setState(()=>_error='الفيديو محفوظ في مساحة التطبيق؛ تعذرت المشاركة: $e');}
  }
  String _name(StudioDraft d)=>d.kind==StudioDraftKind.timeline?TimelineProjectPackage.nameFor(d):p.basename(d.source.path);
  Future<void> _rename(StudioDraft draft)async{
    var name=_name(draft);
    final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('إعادة تسمية المشروع'),content:TextFormField(initialValue:name,maxLength:80,
        decoration:const InputDecoration(labelText:'اسم المشروع'),onChanged:(v)=>name=v),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('إلغاء')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,name),child:const Text('حفظ'))]));
    if(result==null||!mounted)return;
    try{await _draftStore!.renameTimeline(draft.id,TimelineProjectPackage.normalizeName(result));await _load();}
    catch(e){if(mounted)setState(()=>_error='تعذر تغيير الاسم: $e');}
  }
  void _report(double value){if(mounted)setState(()=>_progress=value);}
  Future<void> _export(StudioDraft draft)async{
    if(_locked)return;
    setState((){_working=true;_progress=0;_error=null;});
    try{
      final tmp=await getTemporaryDirectory();
      final package=await TimelineProjectPackage.write(draft,Directory(p.join(tmp.path,'wecut_project_packages')),progress:_report);
      if(!mounted)return;
      await Share.shareXFiles([XFile(package.path,mimeType:'application/octet-stream')],text:_name(draft));
    }catch(e){if(mounted)setState(()=>_error='تعذر تجهيز حزمة المشروع: $e');}
    finally{if(mounted)setState((){_working=false;_progress=null;});}
  }
  Future<void> _import()async{
    if(_locked||_draftStore==null)return;
    setState((){_working=true;_progress=null;_error=null;});
    try{
      final picked=await FilePicker.platform.pickFiles(type:FileType.any,withData:false);
      if(picked==null||!mounted)return;
      final path=picked.files.single.path;
      if(path==null)throw const FormatException('لم يوفر النظام مسار الحزمة.');
      final docs=await getApplicationDocumentsDirectory();
      final draft=await TimelineProjectPackage.read(File(path),Directory(p.join(docs.path,'WE_CUT','project_media')),_draftStore!,progress:_report);
      if(mounted){
        await _load();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('تم استيراد مشروع ${_name(draft)} كنسخة مستقلة.')));
      }
    }catch(e){if(mounted)setState(()=>_error='تعذر استيراد المشروع: $e');}
    finally{if(mounted)setState((){_working=false;_progress=null;});}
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
  Widget build(BuildContext context)=>PopScope(canPop:!_working,child:Scaffold(
    appBar:AppBar(title:const Text('مشروعاتي والاستعادة'),actions:[IconButton(onPressed:_locked?null:_load,tooltip:'تحديث',icon:const Icon(Icons.refresh))]),
    body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
      if(_loading||_working)LinearProgressIndicator(value:_working?_progress:null),
      if(_working)const Text('جاري التحقق من الحزمة ونسخ الوسائط…'),
      FilledButton.icon(onPressed:_locked||_draftStore==null?null:_import,icon:const Icon(Icons.folder_open),label:const Text('استيراد حزمة مشروع .wecut')),
      const SizedBox(height:12),
      TextField(onChanged:(value)=>setState(()=>_query=value.trim().toLowerCase()),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'بحث باسم المشروع')),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_unreadable>0)Text('سجلات غير قابلة للقراءة: $_unreadable. لم يتم حذفها تلقائيًا.'),
      Text('المهام القابلة للاستئناف',style:Theme.of(context).textTheme.titleLarge),
      if(!_loading&&_jobs.isEmpty)const Text('لا توجد دفعات محفوظة للاستئناف.'),
      for(final job in _jobs)Card(child:ListTile(
        leading:const Icon(Icons.restore),title:Text(p.basename(job.plan.source),maxLines:1,overflow:TextOverflow.ellipsis),
        subtitle:Text('دفعات مسجلة: ${job.completed}/${job.plan.batches.length} • ${(job.bytes/(1024*1024)).toStringAsFixed(1)} MiB\n${_date(job.updatedAt)}'),
        onTap:_locked?null:()=>_openJob(job),
        trailing:IconButton(tooltip:'حذف نقطة الاستئناف',icon:const Icon(Icons.delete_outline),onPressed:_locked?null:()=>_remove('حذف نقطة الاستئناف؟',()=>_jobStore!.discard(job.id))))),
      const Divider(),
      Text('المشروعات ومسودات التحرير',style:Theme.of(context).textTheme.titleLarge),
      if(!_loading&&_drafts.isEmpty)const Text('لا توجد مسودات محفوظة.'),
      for(final d in _drafts.where((d)=>_query.isEmpty||_name(d).toLowerCase().contains(_query)||_kind(d.kind).contains(_query)))Card(child:ListTile(
        leading:const Icon(Icons.folder_open),title:Text(_name(d),maxLines:1,overflow:TextOverflow.ellipsis),
        subtitle:Text('${_kind(d.kind)} • ${d.assets.length+1} ملفات\n${_date(d.updatedAt)}',maxLines:2,overflow:TextOverflow.ellipsis),
        onTap:_locked?null:()=>_openDraft(d),
        trailing:PopupMenuButton<String>(enabled:!_locked,tooltip:'إدارة المشروع',onSelected:(value)async{
          if(value=='rename'){await _rename(d);}
          else if(value=='export'){await _export(d);}
          else if(value=='delete'){await _remove('حذف سجل المشروع؟',()=>_draftStore!.delete(d.id));}
        },itemBuilder:(_)=>[
          if(d.kind==StudioDraftKind.timeline)...[
            const PopupMenuItem(value:'rename',child:Text('إعادة التسمية')),
            const PopupMenuItem(value:'export',child:Text('مشاركة حزمة مع الوسائط')),
          ],
          const PopupMenuItem(value:'delete',child:Text('حذف السجل فقط')),
        ]))),
    ])),
  ));
}
