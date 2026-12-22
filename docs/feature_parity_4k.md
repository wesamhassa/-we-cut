# Feature parity / 4K staging

Scope: compare main at 274ebe6803a9eb665b68bb24e8b6b26886801605 with
design/modern-we-cut-ui at b77f4c0ff46aab8ffb5800f281b4328315177924
(merge base e2815c33262ed0ac205573c6fd0f69dada42dd8a).
This is an isolated source candidate, not a release or a merge to main.

- Restore account, guest mode, cloud text, design-audio workspace, transcript
  panel and speech server, clipboard commands, HTTPS link sharing, audio effects,
  audio formats and Arabic UI capabilities from main.
- Preserve existing offline editor, secure imports, resource guards, candidate
  H.264 encoder, watermark, local QA isolation, and native notice checks.
- Do not copy main's automatic APK upload/release workflow.
- Supabase and YouTube dependencies resolved with pinned Flutter 3.50.3;
  CI run 50938943101 passed enforced lock resolution, Flutter analysis and
  bounded design/export plan tests. The resolved lock must be committed and
  verified again before integrating into the current development branch.
- Speech server: 10 mocked tests passed locally; no cloud data or paid services
  were accessed. Manifest test: production and isolated application intent
  filters and idempotence passed. USB script: 9 mocked tests passed, including
  recovery of a completed report after log rotation. Host FFmpeg verified
  mix/concat timing (1.8 / 2.4 s respectively). Android runtime feature
  parity still requires real-device execution. All design video exports retain
  the watermark; audio and image-only exports are unaffected.
- 4K optimization: only known 3840x2160, limited-range 8-bit BT.709 SDR,
  unchanged frame cadence and unchanged native dimensions, with existing
  watermark graph and MP4/MOV/MKV output, may skip identity scaling.
  Local Linux FFmpeg 180-frame filter benchmark, two repeats each:
  original 3.770 / 3.449 s; identity bypass 3.448 / 3.371 s.
  Full frame-MD5 stream hashes matched for both repeats. A fixed-logo-size
  alternative did not match and was rejected. These are filter-only timings,
  not Android end-to-end export speed. All other sources retain old scaling.
- Retest the current 5-minute real-device sample after a full verified build.
  Check native watermark, dimensions, duration, bitrate, source immutability,
  audio, quality, speed, thermal stability and all restored functionality.
  No APK should be uploaded before final approval.
