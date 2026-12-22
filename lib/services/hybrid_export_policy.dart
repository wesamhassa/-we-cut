import 'pro_export_plan.dart';

/// Preserve the existing rendering contract. Hardware bitrate control is not
/// CRF, and a simple Transformer must not replace a timeline/effect graph.
/// The native path independently checks format, dimensions, codec and device.
class HybridExportPolicy {
  static bool eligible(ProExportPlan plan, {required bool android}) {
    plan.validate();
    return android && plan.video && plan.format == 'mp4' &&
        !plan.copyAudio && plan.videoKbps > 0 && plan.durationMs >= 1000 &&
        !plan.selection && plan.startMs == 0 &&
        plan.fps == 0;
  }

  static bool validOutput(ProExportPlan plan, {required int durationMs,
      required bool hasVideo, required bool hasAudio}) =>
      hasVideo && plan.hasAudio == hasAudio &&
      (durationMs-plan.durationMs).abs() <= 350;

  /// Independent output validation for the reference software route.
  /// Audio extraction from a video can legitimately have a different duration.
  static bool validSoftwareOutput(ProExportPlan plan, {required int durationMs,
      required bool hasVideo, required bool hasAudio}) {
    if (durationMs <= 0 || hasVideo != plan.video ||
        hasAudio != (plan.video ? plan.hasAudio : true)) return false;
    if (!plan.video && !plan.selection) return true;
    // A percentage window used to accept 12 seconds of missing video on
    // a ten-minute project. Allow encoder padding without growing with length.
    final tolerance = plan.durationMs < 1000 ? 150 : 500;
    return (durationMs - plan.durationMs).abs() <= tolerance;
  }

  static double nativeProgress(int percent) => percent.clamp(0,100) / 100 * .9;
  static double fallbackProgress(double base, double ratio) =>
      base + (.99-base) * ratio.clamp(0.0,1.0);
}
