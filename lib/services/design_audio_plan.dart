/// Compile only bounded numeric timing settings, never untrusted filter text.
class DesignAudioPlan {
  static String trackFilter({required int inputIndex,required int outputIndex,
    required double start,required double end,required double delay,
    required double volume,required bool mix}) {
    if(inputIndex<0||outputIndex<0||outputIndex>=12||
       [start,end,delay,volume].any((v)=>!v.isFinite)||
       start<0||start>86400||end<0||end>86400||(end!=0&&end<=start)||
       delay<0||delay>3600||volume<0||volume>1) {
      throw const FormatException('Invalid design audio timing');
    }
    final filters=<String>[
      'atrim=start=${start.toStringAsFixed(3)}${end==0?'':':end=${end.toStringAsFixed(3)}'}',
      'asetpts=PTS-STARTPTS','aresample=48000','aformat=sample_fmts=fltp:channel_layouts=stereo',
      'volume=${volume.toStringAsFixed(4)}',
      if(mix&&delay>0)'adelay=${(delay*1000).round()}:all=1',
    ];
    return '[$inputIndex:a:0]${filters.join(',')}[a$outputIndex]';
  }
  static String combine(int tracks,{required bool mix}) {
    if(tracks<1||tracks>12)throw const FormatException('Invalid design track count');
    final labels=List.generate(tracks,(i)=>'[a$i]').join();
    if(tracks==1)return '${labels}anull[outa]';
    return mix?'${labels}amix=inputs=$tracks:duration=longest:normalize=1[outa]'
        :'${labels}concat=n=$tracks:v=0:a=1[outa]';
  }
}
