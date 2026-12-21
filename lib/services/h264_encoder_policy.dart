import 'dart:math' as math;

/// The production backend is unchanged. Only isolated candidate builds opt in.
/// OpenH264 bitrate targets are provisional calibration points, not CRF parity.
class H264EncoderPolicy {
  static const candidate = bool.fromEnvironment('WE_CUT_LGPL_CANDIDATE');
  static const name = candidate ? 'libopenh264' : 'libx264';

  static int candidateKbps({
    required int crf, int maxEdge=0, int fps=0, int videoKbps=0,
    int sourceEdge=0, int sourceFps=0,
  }) {
    if (crf<18 || crf>40 || maxEdge<0 || maxEdge>3840 ||
        fps<0 || fps>60 || videoKbps<0 || videoKbps>30000 ||
        (videoKbps>0 && videoKbps<150)) {
      throw const FormatException('Invalid H.264 rate settings');
    }
    if(videoKbps>0)return videoKbps;
    // Scale a provisional 1080p/30 target; known output edges constrain previews.
    // Unknown legacy graph dimensions/fps retain the 1920/30 defaults.
    // Respect the actual coded source size when known: exports never upscale.
    // Keep earlier conservative defaults for unknown legacy graph geometry.
    final source=sourceEdge>0?sourceEdge.clamp(2,3840).toInt():0;
    final edge=maxEdge==0?(source==0?1920:source):
        (source==0?maxEdge:math.min(source,maxEdge));
    final rate=fps==0?(sourceFps>0?sourceFps.clamp(1,60).toInt():30):fps;
    return (6000*math.pow(edge/1920,2)*rate/30*math.pow(2,(23-crf)/6))
        .round().clamp(150,30000).toInt();
  }

  static List<String> arguments({
    required int crf, String preset='veryfast', int videoKbps=0,
    int maxEdge=0, int fps=0, bool fixedGop=false,
    int sourceEdge=0, int sourceFps=0,
    bool useCandidate=candidate,
  }) {
    if (!useCandidate) {
      return ['-c:v','libx264','-preset',preset,
        if(videoKbps==0)...['-crf','$crf']else...['-b:v','${videoKbps}k'],
        if(fixedGop)...['-g','30','-keyint_min','30','-sc_threshold','0']];
    }
    final kbps=candidateKbps(crf:crf,maxEdge:maxEdge,fps:fps,videoKbps:videoKbps,sourceEdge:sourceEdge,sourceFps:sourceFps);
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
