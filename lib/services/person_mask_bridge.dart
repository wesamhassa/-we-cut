import 'dart:async';
import 'package:flutter/services.dart';
import 'person_isolation_plan.dart';

class PersonDeviceStatus {
  const PersonDeviceStatus(this.availableBytes,this.powerSave,this.lowRam,this.thermalCritical);
  final int availableBytes;
  final bool powerSave,lowRam,thermalCritical;
  bool get preferEconomy=>powerSave||lowRam;
}
class PersonMaskBridge {
  static const _channel=MethodChannel('com.wecut/person_segmentation');
  static final _progress=<String,void Function(double)>{};
  static bool _listening=false;
  static Future<bool> available()async{
    try{return await _channel.invokeMethod<bool>('available')??false;}catch(_){return false;}
  }
  static Future<PersonDeviceStatus> deviceStatus() async {
    final data=await _channel.invokeMapMethod<String,dynamic>('deviceStatus');
    final bytes=data?['availableBytes'];
    if(bytes is! int||bytes<0)throw StateError('Could not determine device storage');
    return PersonDeviceStatus(bytes,data?['powerSave']==true,data?['lowRam']==true,data?['thermalCritical']==true);
  }
  static Future<int> segment(String id,String input,String output,PersonIsolationPlan plan,void Function(double) report)async{
    if(!_listening){
      _channel.setMethodCallHandler((call)async{
        if(call.method=='progress'&&call.arguments is Map){
          final data=call.arguments as Map;
          final id=data['id'],fraction=data['fraction'];
          if(id is String&&fraction is num&&fraction.isFinite)_progress[id]?.call(fraction.clamp(0,1).toDouble());
        }
      });
      _listening=true;
    }
    if(_progress.containsKey(id))throw StateError('Duplicate segmentation ID');
    _progress[id]=report;
    try {
      final size=plan.maskCanvas;
      final result=await _channel.invokeMethod<int>('segment',{'id':id,'input':input,'output':output,
        'width':size.width,'height':size.height,'fps':plan.maskFps,'threshold':plan.threshold,'feather':plan.feather});
      if(result==null||result<=0)throw StateError('No masks generated');
      return result;
    }finally{_progress.remove(id);}
  }
  static Future<void> cancel(String id)async{await _channel.invokeMethod<void>('cancel',{'id':id});}
}
