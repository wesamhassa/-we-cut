import 'pro_export_plan.dart';

/// Preserve the existing rendering contract. Hardware bitrate control is not
/// CRF, and a simple Transformer must not replace a timeline/effect graph.
/// The native path independently checks format, dimensions, codec and device.
class HybridExportPolicy {
  static bool eligible(ProExportPlan plan, {required bool android}) {
    plan.validate();
    return android && plan.video && plan.format == 'mp4' &&
        plan.videoKbps > 0 && plan.durationMs >= 1000 &&
        !plan.selection && plan.startMs == 0 &&
        plan.maxEdge == 0 && plan.fps == 0;
  }

  static bool validOutput(ProExportPlan plan, {required int durationMs,
      required bool hasVideo, required bool hasAudio}) =>
      hasVideo && plan.hasAudio == hasAudio &&
      (durationMs-plan.durationMs).abs() <= (plan.durationMs ~/ 100 > 350 ? plan.durationMs ~/ 100 : 350);

  static double nativeProgress(int percent) => percent.clamp(0,100) / 100 * .9;
  static double fallbackProgress(double base, double ratio) =>
      base + (.99-base) * ratio.clamp(0.0,1.0);
}
