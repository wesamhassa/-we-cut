import 'h264_encoder_policy.dart';

/// Native graph choices are selected with the same compile-time flag as the
/// encoder. Stable GPL builds retain their original filters. Candidate builds
/// use independently implemented parameter mappings on LGPL filters.
class NativeFilterPolicy {
  static const colorFilter = H264EncoderPolicy.candidate ? 'lutyuv' : 'eq';
  static const denoiseFilter = H264EncoderPolicy.candidate ? 'nlmeans' : 'hqdn3d';
  static const backgroundBlur = H264EncoderPolicy.candidate
      ? 'gblur=sigma=16.73:steps=2' : 'boxblur=20:2';

  static String color({double? brightness,double? contrast,double? saturation,
      double? gamma,int precision=4,bool useCandidate=H264EncoderPolicy.candidate}) {
    String n(double v)=>v.toStringAsFixed(precision);
    if(precision<1||precision>6||
        (brightness!=null&&(!brightness.isFinite||brightness.abs()>1))||
        (contrast!=null&&(!contrast.isFinite||contrast<0||contrast>2))||
        (saturation!=null&&(!saturation.isFinite||saturation<0||saturation>3))||
        (gamma!=null&&(!gamma.isFinite||gamma<.1||gamma>3))) {
      throw const FormatException('Invalid color parameters');
    }
    if(!useCandidate) return 'eq='+[
      if(brightness!=null)'brightness=${n(brightness)}',
      if(contrast!=null)'contrast=${n(contrast)}',
      if(saturation!=null)'saturation=${n(saturation)}',
      if(gamma!=null)'gamma=${n(gamma)}',
      if(brightness==null&&contrast==null&&saturation==null&&gamma==null)'brightness=0',
    ].join(':');
    // Use the component's own legal range; do not assume full-range 8-bit
    // pixels. Untouched components are passed through exactly.
    final y=(brightness==null||brightness==0)&&(contrast==null||contrast==1)&&(gamma==null||gamma==1)
      ? 'val' : 'round(minval+(maxval-minval)*pow(clip(((val-minval)/(maxval-minval)-0.5)*${n(contrast??1)}+0.5+${n(brightness??0)},0,1),1/${n(gamma??1)}))';
    final uv=saturation==null||saturation==1 ? 'val'
      : 'round(clip((val-round((minval+maxval)/2))*${n(saturation)}+round((minval+maxval)/2),minval,maxval))';
    // Single filter so a timeline enable expression applies to all channels.
    return "lutyuv=y='$y':u='$uv':v='$uv'";
  }

  static String denoise(double strength,{bool useCandidate=H264EncoderPolicy.candidate}) {
    if(!strength.isFinite||strength<=0||strength>1)throw const FormatException('Invalid denoise strength');
    String n(double v)=>v.toStringAsFixed(5);
    // Small spatial windows bound expense on mobile. This is not a claim
    // that the spatial candidate matches the stable temporal algorithm.
    return useCandidate ? 'nlmeans=s=${n(1+strength*5)}:p=3:r=5:pc=3:rc=5'
      : 'hqdn3d=${n(strength*5)}:${n(strength*3.5)}:${n(strength*6)}:${n(strength*4.5)}';
  }

  static Set<String> parseCapabilities(String logs) =>
      // FFmpeg 8 removed the C column; older builds retain it.
      RegExp(r'^[ \t]*[T.][S.][C.]?[ \t]+(\w+)[ \t]+[AVN|]+->[AVN|]+',multiLine:true)
        .allMatches(logs).map((m)=>m.group(1)!).toSet();
}
