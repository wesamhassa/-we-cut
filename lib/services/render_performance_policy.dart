import 'dart:async';
import 'dart:math' as math;

const mib=1024*1024;

/// Optional native measurements; unknown telemetry is handled conservatively.
class PersonDeviceStatus {
  const PersonDeviceStatus(this.availableBytes,this.powerSave,this.lowRam,this.thermalCritical,
    {this.availableMemoryBytes,this.memoryPressure=false,this.thermalSevere=false,this.cpuCount});
  final int availableBytes;
  final bool powerSave,lowRam,thermalCritical,memoryPressure,thermalSevere;
  final int? availableMemoryBytes,cpuCount;
  bool get preferEconomy=>powerSave||lowRam||memoryPressure||thermalSevere||(availableMemoryBytes!=null&&availableMemoryBytes!<512*mib)||(cpuCount!=null&&cpuCount!<=2);
}
class RenderResourceException implements Exception {
  const RenderResourceException(this.message);
  final String message;
  @override
  String toString()=>message;
}
class RenderPerformancePolicy {
  const RenderPerformancePolicy._(this.status);
  final PersonDeviceStatus? status;
  factory RenderPerformancePolicy.fromStatus(PersonDeviceStatus? status)=>RenderPerformancePolicy._(status);
  bool get economy=>status?.preferEconomy??true;
  int get encoderThreads=>economy?1:2;
  /// Preserve 4K and the requested codec/quality, but reduce frame buffering
  /// on memory-constrained devices. This is a conservative heuristic, not
  /// a promise that an arbitrarily large input will fit in available RAM.
  static const highResolutionMemoryBudget=1536*mib;
  bool get constrainedHighResolutionMemory =>
      status?.availableMemoryBytes==null || status!.availableMemoryBytes!<highResolutionMemoryBudget;
  int encoderThreadsFor({int sourceEdge=0}) {
    if(economy)return 1;
    // An HD output may still decode a 4K input; unknown input geometry
    // must remain conservative on a memory-constrained device.
    final highResolution=sourceEdge<=0||sourceEdge>1920;
    return highResolution&&constrainedHighResolutionMemory?1:2;
  }
  int get automaticPreviewFrames=>economy?90:180;
  int get cacheBytes{
    final free=status?.availableBytes;
    if(free==null)return 48*mib;
    if(free<96*mib)return 0;
    return math.min(economy?48*mib:192*mib,free~/8);
  }
  int get cacheEntries=>economy?16:48;
  static const reserve=48*mib;
  /// Known output size (CBR/PCM estimates) is used for initial admission.
  /// CRF and other variable output sizes are unknown, so keep a floor and
  /// monitor space while encoding; this is not a guarantee of final size.
  static RenderResourceException? blocked(PersonDeviceStatus? status,{int? estimatedOutputBytes}){
    if(status==null)return null;
    if(status.thermalCritical)return const RenderResourceException('حرارة الجهاز حرجة. أوقف المعالجة واتركه يبرد ثم حاول مجددًا.');
    final estimate=estimatedOutputBytes??0;
    final needed=reserve+math.max(0,estimate);
    if(status.availableBytes<needed)return const RenderResourceException('المساحة الحرة غير كافية للمعالجة بأمان. حرّر مساحة ثم أعد المحاولة.');
    return null;
  }
}

/// A per-operation guard. It never cancels all native sessions. The caller
/// cancels only its own session and removes its own incomplete output.
class RenderResourceGuard {
  RenderResourceGuard(this.readStatus,{this.interval=const Duration(seconds:4)});
  final Future<PersonDeviceStatus?> Function() readStatus;
  final Duration interval;
  Timer? _timer;
  bool _closed=false,_polling=false;
  RenderResourceException? failure;
  void Function(RenderResourceException)? _onBlocked;
  Future<PersonDeviceStatus?> _safeRead()async{
    try{return await readStatus().timeout(const Duration(seconds:2));}catch(_){return null;}
  }
  Future<RenderPerformancePolicy> start({int? estimatedOutputBytes,required void Function(RenderResourceException) onBlocked})async{
    if(_closed||_timer!=null)throw StateError('Resource guard already used');
    final status=await _safeRead();
    final block=RenderPerformancePolicy.blocked(status,estimatedOutputBytes:estimatedOutputBytes);
    if(block!=null)throw block;
    _onBlocked=onBlocked;
    _timer=Timer.periodic(interval,(_)=>unawaited(poll()));
    return RenderPerformancePolicy.fromStatus(status);
  }
  Future<void> poll()async{
    if(_closed||_polling||failure!=null)return;
    _polling=true;
    try{
      final status=await _safeRead();
      if(_closed)return;
      final block=RenderPerformancePolicy.blocked(status);
      if(block!=null){failure=block;_timer?.cancel();_onBlocked?.call(block);}
    }finally{_polling=false;}
  }
  void check(){final e=failure;if(e!=null)throw e;}
  void close(){_closed=true;_timer?.cancel();_onBlocked=null;}
}
