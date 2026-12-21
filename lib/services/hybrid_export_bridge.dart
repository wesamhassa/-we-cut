import 'dart:async';
import 'package:flutter/services.dart';
import 'hybrid_export_policy.dart';
import 'pro_export_plan.dart';

class HybridExportBridge {
  HybridExportBridge(this.id);
  final String id;
  static const _channel=MethodChannel('com.wecut/hybrid_export');
  bool _cancelled=false;

  Future<void> cancel() async {
    _cancelled=true;
    try { await _channel.invokeMethod<void>('cancel',{'id':id}); }
    on MissingPluginException { } on PlatformException { }
  }

  Future<bool> run(String input,String output,ProExportPlan plan,void Function(double) progress,{String? watermarkPath}) async {
    if(_cancelled || plan.watermark != (watermarkPath != null))return false;
    Timer? timer;
    var finished=false,polling=false;
    try {
      final future=_channel.invokeMapMethod<String,dynamic>('start',{
        'id':id,'input':input,'output':output,'durationMs':plan.durationMs,
        'maxEdge':plan.maxEdge,'watermark':watermarkPath,'hasAudio':plan.hasAudio,'videoKbps':plan.videoKbps,'audioKbps':plan.audioKbps,
      });
      timer=Timer.periodic(const Duration(milliseconds:350),(_) async {
        if(finished||_cancelled||polling)return;
        polling=true;
        try{
          final value=await _channel.invokeMethod<int>('progress',{'id':id});
          if(!finished&&!_cancelled&&value!=null)progress(HybridExportPolicy.nativeProgress(value));
        }catch(_){ }finally{polling=false;}
      });
      final result=await future;
      return !_cancelled&&result?['status']=='success' && result?['watermark']==plan.watermark;
    }on MissingPluginException { return false; }
    on PlatformException { return false; }
    finally{finished=true;timer?.cancel();}
  }
}
