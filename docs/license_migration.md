# License migration — isolated experiment only

Production remains pinned to the existing Full GPL FFmpeg Kit build to preserve
functionality until parity and licensing have been established. The final
release gate remains pending. No distribution model is assumed.

Candidate: `ffmpeg_kit_flutter_new_full: 3.0.0`, whose publisher lists OpenH264
and omits the GPL codecs in the Full configuration:
https://pub.dev/packages/ffmpeg_kit_flutter_new_full/versions/3.0.0
Existing package: https://pub.dev/packages/ffmpeg_kit_flutter_new/versions/4.7.2
FFmpeg requirements: https://ffmpeg.org/legal.html
Media3: https://developer.android.com/media/media3/transformer/getting-started

The isolated workflow resolves the candidate, lists exact GPL-dependent code
locations, checks Dart API compatibility, compiles ARM64, verifies native
configure evidence and package layout, and discards the build output. It
never uploads an APK or modifies the development branch's production lock.

It intentionally does not silently rewrite CRF/preset, codecs, or filters.
OpenH264 bitrate control differs from x264 CRF. Required before replacement:
1. Map every affected callsite and test alternatives for quality modes and
   all video/audio formats, transitions and timeline effects.
2. Test actual Android outputs, audio sync, visual quality, duration, size,
   speed and fallback at several bitrates.
3. Verify native source/build provenance, exact license text and notices,
   source availability/relinking where applicable, third-party assets and
   codec patent/distribution obligations with qualified review.
4. Approve distribution and update release compliance with evidence.
No marker test constitutes legal clearance. The existing gate is not relaxed.

First candidate run 50858024101 compiled successfully and identified 17 x264
locations; the strict audit rejected the fat APK because it included other
ABIs. The isolated build now explicitly produces an ARM64 split; the same
fail-closed native checks remain mandatory. This does not clear licensing.
