# Hybrid Media3 / FFmpeg export and ABI packaging — development

## Scope and safety
- Native Android hardware route is restricted to original-FPS, bounded-size (without upscaling),
  whole MP4 video exports using an explicit bitrate (not CRF). Android API 29+
  is required for reliable hardware encoder classification. It checks file
  paths, supported encoder dimensions/rate, SDR AVC input (no rotation, no HDR),
  track count, duration, actual hardware encoder, output AVC/AAC, dimensions,
  rate when available, and size. The Dart layer independently probes duration
  and stream presence; non-fast-start MP4 is remuxed without re-encoding before
  publication. Cancellation and resource guards are per job.
- The existing FFmpeg export path remains an automatic fallback for unsupported
  devices/files, all other formats, ranges, incompatible resizing, frame-rate adjustments,
  CRF, advanced graph/effect/layer/timeline processing, and failed native output.
  No editing functions were removed. The accelerated path does not yet cover
  the general multi-track editor or every export mode.
- No claim of identical perceptual quality, battery improvement, or hardware
  speed until device tests. The full native FFmpeg GPL variant is still
  present to preserve features; Media3 architecture is a step toward migration,
  not GPL clearance. The release compliance gate remains pending.

## Development quality improvements
- Whole compatible SDR MP4 exports may now use Media3 at a bounded long edge,
  with even dimensions, hardware capability and output verification; accurate
  selections remain in FFmpeg.
- The export screen allows automatic acceleration or software-only comparison
  and shows the successful engine, total encoding/validation time and size.
  Prior completed output remains available if a retry fails.
- Software exports verify expected stream layout, applicable duration and
  MP4/MOV/M4A fast-start layout before exposing success.
- Structural validation does not prove identical visual quality. Real device
  tests and distribution review are still required.

## Reproducible build and delivery
Previous verified universal build 50820623547: 252.5 MB, 120 Dart packages,
51 native libraries. The new build uses the existing resolved Flutter 3.50.3,
exact pubspec.lock (SHA-256 6e3e59fcbedaca5573d146708f50cbba8717af25de011d51d97ea32bf2e22b62
from the previous run), and Media3 Transformer 1.9.2 (matched to the prior
Android Media3 dependencies). New workflow builds three independent APKs
(arm64-v8a, armeabi-v7a, x86_64), inspects size and exact native payload of
each, verifies signatures and 64-bit 16 KiB alignment, and inventories all
three together. Only the compatible ABI package would be delivered at final
release, not all three to each device. This reduces per-device download size,
not the size of each ABI's native FFmpeg engine. The 252 MB rounded baseline
is a conservative budget; actual reduction is CI-measured. Ordinary pushes
never upload APKs. See https://docs.flutter.dev/deployment/android and
https://developer.android.com/media/media3/transformer/getting-started.

## Required device comparison before release
Run identical 1080p 30 FPS and 720p AVC/SDR clips with speech at 4 Mbps video,
192 kbps audio; also silent clips, HDR, rotate, odd dimensions, 60 FPS,
CRF, size/fps changes, trimmed selection and non-MP4 audio/video. Verify
selected route, decoded frames, duration, audio continuity, fast-start,
bitrate, file size, visual/audio quality (SSIM/PSNR or review), time,
temperature, cancellation, unsupported codec and low-storage fallback.
Test Android 10+ real ARM devices, plus old API path FFmpeg; compare
three repeats of each engine. Desktop smoke checks and CI compilation alone
cannot prove actual Android hardware acceleration or speed.
