import 'h264_encoder_policy.dart';
import 'media_intake_policy.dart';
import 'brand_watermark.dart';

/// Immutable export options; independent of Flutter and native FFmpeg.
class ProExportPlan {
  const ProExportPlan({
    required this.video, required this.format, required this.durationMs,
    required this.hasAudio, this.startMs = 0, this.selection = false,
    this.maxEdge = 0, this.fps = 0, this.crf = 23, this.videoKbps = 0,
    this.audioKbps = 192, this.sampleRate = 48000, this.channels = 2,
    this.watermark = false, this.copyAudio = false,
  });

  final bool video, hasAudio, selection, watermark, copyAudio;
  final String format;
  final int durationMs, startMs, maxEdge, fps, crf, videoKbps;
  final int audioKbps, sampleRate, channels;

  static const videoFormats = ['mp4', 'mov', 'mkv'];
  static const legacyVideoFormats = ['avi', 'webm'];
  static const audioFormats = ['mp3', 'm4a', 'wav', 'flac'];
  static const edges = [0, 854, 1280, 1920, 3840];
  static const frameRates = [0, 24, 25, 30, 60];
  static const audioRates = [96, 128, 192, 256, 320];

  bool get losslessAudio => !video && (format == 'wav' || format == 'flac');

  void validate() {
    if (!(video ? [...videoFormats, ...legacyVideoFormats] : audioFormats).contains(format) ||
        !video && (watermark || copyAudio) || copyAudio && !watermark ||
        durationMs <= 0 || startMs < 0 || startMs > 0 && !selection ||
        !video && !hasAudio || !edges.contains(maxEdge) ||
        !frameRates.contains(fps) || crf < 18 || crf > 35 ||
        videoKbps != 0 && (videoKbps < 150 || videoKbps > 30000) ||
        !audioRates.contains(audioKbps) ||
        ![44100, 48000].contains(sampleRate) || ![1, 2].contains(channels)) {
      throw const FormatException('Invalid export settings');
    }
  }

  /// Single-pass bitrate budget, with 5% left for muxing overhead.
  /// Returns null for a size that would require an unsupported bitrate.
  static int? bitrateForSize(double mb, int durationMs, int audioKbps) {
    if (!mb.isFinite || mb <= 0 || durationMs <= 0 || audioKbps < 0) return null;
    final rate = (mb * 8000000 * 0.95 / durationMs - audioKbps);
    if (!rate.isFinite || rate < 150 || rate > 30000) return null;
    return rate.floor();
  }

  /// Decimal MB; null for CRF/FLAC because content determines their sizes.
  double? get estimatedMb {
    if (video) {
      if (videoKbps == 0) return null;
      return (videoKbps + (hasAudio ? audioKbps : 0)) * durationMs / 8000000 * 1.05;
    }
    if (format == 'flac') return null;
    if (format == 'wav') return (sampleRate * channels * 16 * durationMs / 8000000000) + 0.0001;
    return audioKbps * durationMs / 8000000 * 1.03;
  }

  /// Strictly tagged, limited-range 8-bit BT.709 SDR sources only. Untagged,
  /// HDR, full-range, RGB and other color spaces retain the original graph.
  static bool directWatermarkEligible(Map? properties) =>
      properties?['pix_fmt']=='yuv420p'&&properties?['color_range']=='tv'&&
      properties?['color_space']=='bt709'&&properties?['color_transfer']=='bt709'&&
      properties?['color_primaries']=='bt709';

  /// Only the measured UHD landscape SDR path may skip an identity resize.
  /// Keep the existing graph when dimensions, cadence or colors differ.
  bool canBypassIdentityScale({required int sourceWidth, required int sourceHeight,
      required bool directYuv420Watermark}) =>
      video && watermark && directYuv420Watermark && fps == 0 &&
      sourceWidth == 3840 && sourceHeight == 2160 &&
      (maxEdge == 0 || maxEdge == 3840) &&
      ['mp4', 'mov', 'mkv'].contains(format);

  List<String> arguments(String input, String output,{int? encoderThreads, String? watermarkPath, int sourceEdge=0, int sourceFps=0, int sourceWidth=0, int sourceHeight=0, bool directYuv420Watermark=false}) {
    validate();
    if (encoderThreads!=null&&(encoderThreads<1||encoderThreads>2))throw const FormatException('Invalid thread budget');
    if (input.isEmpty || output.isEmpty || input == output) {
      throw const FormatException('Input and output must differ');
    }
    if (watermark != (watermarkPath != null) || watermarkPath == input || watermarkPath == output) {
      throw const FormatException('Invalid watermark asset');
    }
    String sec(int ms) => (ms / 1000).toStringAsFixed(3);
    final args = <String>['-y', if(encoderThreads!=null)...['-filter_threads','1','-threads','$encoderThreads'], if (selection) ...['-ss', sec(startMs)], ...MediaIntakePolicy.inputOptions,'-i', input,
      if (watermark) ...MediaIntakePolicy.inputOptions, if (watermark) ...['-i', watermarkPath!],
      if (selection) ...['-t', sec(durationMs)]];
    if (video) {
      // Bound the long edge without upscaling; ensure H.264-even dimensions.
      final scale = canBypassIdentityScale(sourceWidth:sourceWidth,sourceHeight:sourceHeight,
          directYuv420Watermark:directYuv420Watermark) ? 'null' : maxEdge == 0
          ? 'scale=trunc(iw/2)*2:trunc(ih/2)*2'
          : "scale=w='min(iw,$maxEdge)':h='min(ih,$maxEdge)':force_original_aspect_ratio=decrease:force_divisible_by=2";
      final filter = '$scale${fps == 0 ? '' : ',fps=$fps'}';
      args.addAll([
        if (watermark) ...['-filter_complex_threads','1','-filter_complex',BrandWatermark.graph(filter,directYuv420:directYuv420Watermark),'-map','[branded]']
        else ...['-map','0:v:0','-vf',filter],
        '-map','0:a:0?',
        if (format == 'webm') ...['-c:v','libvpx-vp9','-deadline','good','-cpu-used','4',
          '-b:v', videoKbps == 0 ? '0' : '${videoKbps}k', if(videoKbps==0)...['-crf','$crf']]
        else if (format == 'avi') ...['-c:v','mpeg4','-q:v','3']
        else ...H264EncoderPolicy.arguments(crf:crf,videoKbps:videoKbps,maxEdge:maxEdge,fps:fps,sourceEdge:sourceEdge,sourceFps:sourceFps),
        '-pix_fmt','yuv420p',
        if (copyAudio) ...['-c:a','copy']
        else ...['-c:a',format == 'webm' ? 'libopus' : format == 'avi' ? 'libmp3lame' : 'aac','-b:a','${audioKbps}k'],
        if (format == 'mp4' || format == 'mov') ...['-movflags', '+faststart'],
      ]);
    } else {
      final codec = switch (format) {
        'mp3' => 'libmp3lame', 'm4a' => 'aac', 'wav' => 'pcm_s16le', _ => 'flac',
      };
      args.addAll(['-map', '0:a:0', '-vn', '-c:a', codec,
        '-ar', '$sampleRate', '-ac', '$channels',
        if (!losslessAudio) ...['-b:a', '${audioKbps}k'],
        if (format == 'm4a') ...['-movflags', '+faststart'],
      ]);
    }
    return [...args, if(encoderThreads!=null)...['-threads','$encoderThreads'], output];
  }
}
