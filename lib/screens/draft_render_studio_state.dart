import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../services/recovery_files.dart';
import '../services/studio_draft_store.dart';
import 'effects_studio_screen.dart';

/// Debounced local snapshots; flush on navigation, backgrounding and export.
abstract class DraftRenderStudioState<T extends StatefulWidget> extends RenderStudioState<T> with WidgetsBindingObserver {
  StudioDraftKind get draftKind;
  File get draftSource;
  Map<String,dynamic> captureDraft();
  List<String> get draftAssets;
  void restoreDraft(Map<String,dynamic> data);
  StudioDraftStore? _store;
  RecoveryFileStamp? _stamp;
  bool _draftEnabled=false;
  String? _lastPayload;
  String? draftWarning;
  Timer? _timer;
  ({Map<String,dynamic> data,List<String> assets,String json})? _snapshot;
  Future<void> _inFlight=Future.value();
  bool _disposing=false;

  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
  Future<void> initializeDraft({Map<String,dynamic>? overrideData})async{
    try{
      final docs=await getApplicationDocumentsDirectory();
      _store=StudioDraftStore(Directory(p.join(docs.path,'WE_CUT','recovery','drafts')));
      _stamp=await RecoveryFileStamp.capture(draftSource.path);
      final saved=overrideData==null?await _store!.load(draftKind,draftSource.path):null;
      if(saved!=null&&!await saved.filesAvailable())throw StateError('أحد ملفات المسودة مفقود أو تغيّر.');
      if(!mounted)return;
      if(overrideData!=null){super.setState(()=>restoreDraft(overrideData));}
      else if(saved!=null){super.setState(()=>restoreDraft(saved.data));}
      _lastPayload=jsonEncode(captureDraft());
      _draftEnabled=true;
      if(draftKind==StudioDraftKind.timeline&&saved==null){await saveDraftNow();}
    }catch(e){
      if(mounted)super.setState(()=>draftWarning='تعذر استعادة المسودة؛ الحفظ التلقائي متوقف لحماية المسودة السابقة. $e');
    }
  }
  @override
  void setState(VoidCallback fn){
    super.setState(fn);
    if(!_draftEnabled||_disposing||busy)return;
    try{
      final data=captureDraft();
      final json=jsonEncode(data);
      if(json==_lastPayload)return;
      _lastPayload=json;
      _snapshot=(data:jsonDecode(json) as Map<String,dynamic>,assets:List.of(draftAssets),json:json);
      _timer?.cancel();
      _timer=Timer(const Duration(milliseconds:350),()=>unawaited(flushDraft()));
    }catch(_){}
  }
  Future<void> flushDraft(){
    _timer?.cancel();
    final snapshot=_snapshot,store=_store,stamp=_stamp;
    if(snapshot==null||store==null||stamp==null)return _inFlight;
    final kind=draftKind;
    _snapshot=null;
    _inFlight=_inFlight.then((_)async{
      try{
        await store.save(kind,stamp,snapshot.data,snapshot.assets);
        if(mounted&&!_disposing&&draftWarning!=null)super.setState(()=>draftWarning=null);
      }catch(e){
        // Retain the newest snapshot for a later retry.
        if(_lastPayload==snapshot.json)_snapshot??=snapshot;
        if(mounted&&!_disposing)super.setState(()=>draftWarning='تعذر حفظ المسودة: $e');
      }
    });
    return _inFlight;
  }
  Future<bool> saveDraftNow()async{
    if(!_draftEnabled||_disposing)return false;
    final data=captureDraft(),json=jsonEncode(data);
    _lastPayload=json;
    _snapshot=(data:jsonDecode(json) as Map<String,dynamic>,assets:List.of(draftAssets),json:json);
    await flushDraft();
    return _snapshot==null&&draftWarning==null;
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state!=AppLifecycleState.resumed)unawaited(flushDraft());
  }
  @override
  void dispose(){
    _disposing=true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(flushDraft());
    super.dispose();
  }
  List<Widget> draftStatus()=>[
    if(draftWarning!=null)Text(draftWarning!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_draftEnabled&&draftWarning==null)const Text('الحفظ التلقائي مفعّل',style:TextStyle(fontSize:12)),
  ];
}
