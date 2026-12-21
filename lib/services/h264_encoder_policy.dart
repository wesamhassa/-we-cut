import 'dart:math' as math;

/// The production backend is unchanged. Only isolated candidate builds opt in.
/// OpenH264 bitrate targets are provisional calibration points, not CRF parity.
class H264EncoderPolicy {
  static const candidate = bool.fromEnvironment('WE_CUT_LGPL_CANDIDATE');
  static const name = candidate ? 'libopenh264' : 'libx264';

  static int candidateKbps({
    required int crf, int maxEdge=0, int fps=0, int videoKbps=0,
  }) {
    if (crf<18 || crf>40 || maxEdge<0 || maxEdge>3840 ||
        fps<0 || fps>60 || videoKbps<0 || videoKbps>30000 ||
        (videoKbps>0 && videoKbps<150)) {
      throw const FormatException('Invalid H.264 rate settings');
    }
    if(videoKbps>0)return videoKbps;
    // Scale a provisional 1080p/30 target; known output edges constrain previews.
    // Unknown source dimensions/fps use 1920/30 until input probing is integrated.
    final edge=maxEdge==0?1920:maxEdge;
    final rate=fps==0?30:fps;
    return (6000*math.pow(edge/1920,2)*rate/30*math.pow(2,(23-crf)/6))
        .round().clamp(150,30000).toInt();
  }

  static List<String> arguments({
    required int crf, String preset='veryfast', int videoKbps=0,
    int maxEdge=0, int fps=0, bool fixedGop=false,
    bool useCandidate=candidate,
  }) {
    if (!useCandidate) {
      return ['-c:v','libx264','-preset',preset,
        if(videoKbps==0)...['-crf','$crf']else...['-b:v','${videoKbps}k'],
        if(fixedGop)...['-g','30','-keyint_min','30','-sc_threshold','0']];
    }
    final kbps=candidateKbps(crf:crf,maxEdge:maxEdge,fps:fps,videoKbps:videoKbps);
    return ['-c:v','libopenh264','-rc_mode','bitrate','-allow_skip_frames','0',
      '-b:v','${kbps}k','-pix_fmt','yuv420p',if(fixedGop)...['-g','30']];
  }

  /// All values are internal numeric/enum options, not user command fragments.
  static String text({required int crf,String preset='veryfast',int maxEdge=0,int fps=0}) =>
      arguments(crf:crf,preset:preset,maxEdge:maxEdge,fps:fps).join(' ');

  /// Lossy H.264 is not an acceptable substitute for an alpha-mask archive.
  static List<String> maskArguments({bool useCandidate=candidate}) =>
      useCandidate ? ['-c:v','ffv1','-level','3','-pix_fmt','gray','-color_range','pc']
        : ['-c:v','libx264','-crf','0','-preset','ultrafast','-pix_fmt','gray','-color_range','pc'];
}
