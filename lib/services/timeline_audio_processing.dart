import 'dart:convert';
import 'dart:math' as math;

double audioAmplitude(double db)=>math.pow(10,db/20).toDouble();
String _n(double v)=>v.toStringAsFixed(6);

enum TimelineAudioPreset {original,cleanSpeech,voiceover,music}
enum TimelineLoudnessTarget {
  off('بدون توحيد',null),speech('الكلام والبودكاست · -16 LUFS',-16),
  online('محتوى المنصات · -14 LUFS',-14),broadcast('مستوى منخفض · -23 LUFS',-23);
  const TimelineLoudnessTarget(this.label,this.lufs);
  final String label;
  final int? lufs;
}

/// Parameter-only, immutable processing controls. All input is numeric or an
/// enum; no arbitrary native filter syntax is accepted from projects.
class TimelineAudioSettings {
  const TimelineAudioSettings({this.noiseDb=0,this.noiseFloor=-50,this.highPassHz=0,
    this.lowDb=0,this.midDb=0,this.highDb=0,this.compressor=false,this.thresholdDb=-20,this.ratio=3});
  final double noiseDb,noiseFloor,lowDb,midDb,highDb,thresholdDb,ratio;
  final int highPassHz;
  final bool compressor;
  bool get active=>noiseDb>0||highPassHz>0||lowDb!=0||midDb!=0||highDb!=0||compressor;
  // FFmpeg afftdn's 48 kHz FFT overlap introduces 25 ms / 1200 samples.
  // Pad and compensate explicitly before extracting a timeline interval.
  int get latencySamples=>noiseDb>0?1200:0;
  static TimelineAudioSettings preset(TimelineAudioPreset preset)=>switch(preset){
    TimelineAudioPreset.original=>const TimelineAudioSettings(),
    TimelineAudioPreset.cleanSpeech=>const TimelineAudioSettings(noiseDb:9,highPassHz:80,lowDb:-2,midDb:2,highDb:1,compressor:true),
    TimelineAudioPreset.voiceover=>const TimelineAudioSettings(noiseDb:12,highPassHz:90,lowDb:-2,midDb:3,highDb:1,compressor:true,thresholdDb:-22,ratio:3.5),
    TimelineAudioPreset.music=>const TimelineAudioSettings(lowDb:1,highDb:1,compressor:true,thresholdDb:-14,ratio:2),
  };
  TimelineAudioSettings withValues({double? noiseDb,double? noiseFloor,int? highPassHz,double? lowDb,double? midDb,double? highDb,
    bool? compressor,double? thresholdDb,double? ratio})=>TimelineAudioSettings(noiseDb:noiseDb??this.noiseDb,noiseFloor:noiseFloor??this.noiseFloor,
      highPassHz:highPassHz??this.highPassHz,lowDb:lowDb??this.lowDb,midDb:midDb??this.midDb,highDb:highDb??this.highDb,
      compressor:compressor??this.compressor,thresholdDb:thresholdDb??this.thresholdDb,ratio:ratio??this.ratio);
  void validate(){
    bool range(double v,double min,double max)=>v.isFinite&&v>=min&&v<=max;
    if(!range(noiseDb,0,24)||!range(noiseFloor,-65,-25)||(highPassHz!=0&&(highPassHz<40||highPassHz>200))||
      !range(lowDb,-12,12)||!range(midDb,-12,12)||!range(highDb,-12,12)||!range(thresholdDb,-36,-8)||!range(ratio,1.5,6)){
      throw const FormatException('إعدادات المعالجة الصوتية خارج النطاق.');
    }
  }
  List<String> filters(int samples){
    validate();
    if(samples<=0)throw const FormatException('Invalid sample interval');
    return [
      if(highPassHz>0)'highpass=f=$highPassHz:p=2',
      if(noiseDb>0)...[
        'apad=pad_len=$latencySamples',
        'afftdn=nr=${_n(noiseDb)}:nf=${_n(noiseFloor)}:tn=0',
        'atrim=start_sample=$latencySamples:end_sample=${samples+latencySamples},asetpts=N/SR/TB',
      ],
      if(lowDb!=0)'equalizer=f=120:t=q:w=0.9:g=${_n(lowDb)}',
      if(midDb!=0)'equalizer=f=1000:t=q:w=1:g=${_n(midDb)}',
      if(highDb!=0)'equalizer=f=5000:t=q:w=1:g=${_n(highDb)}',
      if(compressor)'acompressor=threshold=${_n(audioAmplitude(thresholdDb))}:ratio=${_n(ratio)}:attack=10:release=120:makeup=1:knee=2:detection=rms:link=maximum',
    ];
  }
  Map<String,dynamic> toJson()=>{'noiseDb':noiseDb,'noiseFloor':noiseFloor,'highPassHz':highPassHz,'lowDb':lowDb,'midDb':midDb,'highDb':highDb,
    'compressor':compressor,'thresholdDb':thresholdDb,'ratio':ratio};
  factory TimelineAudioSettings.fromJson(Map<String,dynamic> j){
    final settings=TimelineAudioSettings(noiseDb:(j['noiseDb'] as num).toDouble(),noiseFloor:(j['noiseFloor'] as num).toDouble(),
      highPassHz:j['highPassHz'] as int,lowDb:(j['lowDb'] as num).toDouble(),midDb:(j['midDb'] as num).toDouble(),
      highDb:(j['highDb'] as num).toDouble(),compressor:j['compressor'] as bool,
      thresholdDb:(j['thresholdDb'] as num).toDouble(),ratio:(j['ratio'] as num).toDouble());
    settings.validate();return settings;
  }
}

class TimelineAudioMaster {
  const TimelineAudioMaster({this.gainDb=0,this.target=TimelineLoudnessTarget.off});
  final double gainDb;
  final TimelineLoudnessTarget target;
  static const targetPeak=-1.5,targetRange=11;
  void validate(){
    if(!gainDb.isFinite||gainDb< -12||gainDb>12)throw const FormatException('Master gain outside range');
  }
  TimelineAudioMaster withValues({double? gainDb,TimelineLoudnessTarget? target})=>TimelineAudioMaster(gainDb:gainDb??this.gainDb,target:target??this.target);
  Map<String,dynamic> toJson()=>{'gainDb':gainDb,'target':target.name};
  factory TimelineAudioMaster.fromJson(Map<String,dynamic> j){
    final master=TimelineAudioMaster(gainDb:(j['gainDb'] as num).toDouble(),target:TimelineLoudnessTarget.values.byName(j['target'] as String));
    master.validate();return master;
  }
  String loudnessExpression({TimelineLoudnessMeasurement? measured,bool analysis=false}){
    validate();
    if(target==TimelineLoudnessTarget.off)throw const FormatException('Loudness target is off');
    final core='loudnorm=I=${target.lufs}:TP=$targetPeak:LRA=$targetRange';
    if(analysis)return '$core:print_format=json';
    if(measured==null)return '$core:linear=false:print_format=none';
    measured.validate();
    if(measured.unmeasurable)throw const FormatException('Cannot normalize an unmeasurable mix');
    return '$core:measured_I=${_n(measured.integrated)}:measured_TP=${_n(measured.truePeak)}:measured_LRA=${_n(measured.range)}:'
      'measured_thresh=${_n(measured.threshold)}:offset=${_n(measured.offset)}:linear=true:print_format=none';
  }
}

/// Parse the actual FFmpeg loudnorm first-pass JSON rather than guessing gain.
/// A gated/silent input is explicitly identified and left unnormalized.
class TimelineLoudnessMeasurement {
  const TimelineLoudnessMeasurement(this.integrated,this.truePeak,this.range,this.threshold,this.offset,{this.unmeasurable=false});
  final double integrated,truePeak,range,threshold,offset;
  final bool unmeasurable;
  void validate(){
    if(unmeasurable)return;
    bool inRange(double v,double a,double b)=>v.isFinite&&v>=a&&v<=b;
    if(!inRange(integrated,-99,0)||!inRange(truePeak,-99,99)||!inRange(range,0,99)||
      !inRange(threshold,-99,0)||!inRange(offset,-99,99))throw const FormatException('Invalid loudness measurement');
  }
  factory TimelineLoudnessMeasurement.fromLog(String log){
    final matches=RegExp(r'\{[^{}]*"input_i"[^{}]*\}',multiLine:true).allMatches(log).toList();
    if(matches.isEmpty)throw const FormatException('لا توجد نتيجة قياس loudnorm.');
    final j=jsonDecode(matches.last.group(0)!) as Map<String,dynamic>;
    double number(String key){
      final value=j[key];if(value is! String&&value is! num)throw const FormatException('Missing loudness metric');
      return double.tryParse(value.toString())??(value=='-inf'?double.negativeInfinity:value=='inf'?double.infinity:double.nan);
    }
    final i=number('input_i'),tp=number('input_tp'),lra=number('input_lra'),threshold=number('input_thresh'),offset=number('target_offset');
    if(i==double.negativeInfinity&&tp.isFinite||i==double.negativeInfinity&&tp==double.negativeInfinity){
      return const TimelineLoudnessMeasurement(0,0,0,0,0,unmeasurable:true);
    }
    final m=TimelineLoudnessMeasurement(i,tp,lra,threshold,offset);m.validate();return m;
  }
}
