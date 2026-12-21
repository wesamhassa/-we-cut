# Person isolation (development branch)

The Android implementation uses Google MediaPipe Tasks Vision 0.10.26 and the
unmodified Apache-2.0 selfie square segmentation model. The model is downloaded
by scripts/prepare_person_model.py at build time, and its SHA-256 and size must
match the constants in that script. No videos or masks are uploaded.

The repository intentionally generates the Flutter Android Gradle project:
1. flutter create --platforms=android --project-name we_cut --org com.wecut .
2. Follow the Android minimum SDK and manifest setup in .github/workflows/android-build.yml.
3. python3 scripts/prepare_person_model.py
4. flutter pub get
5. flutter analyze / build as appropriate.

The studio exports the **selected** interval of up to 30 seconds, not the entire
source if it is longer. The preview is up to 6 seconds. Source frames are
normalized to a maximum 256-pixel inference canvas at 15 Hz. A float confidence
mask is refined and exported as grayscale, then FFmpeg composites it at output
resolution (up to 1920 pixels on the long edge, 30 fps). Audio is retained.
Raw frame files and masks are capped by interval length and removed after
completion or cancellation. Original source media is never modified.

Model inference is not identity recognition; prominent people can be included
as a group. Fine hair, occlusions, fast movement and low light may cause
inaccurate masks. The 15-Hz mask is sampled at 30 fps during compositing; it is
not a per-frame 30-Hz neural inference. Device performance and native inference
must be verified on actual Android hardware before final release.

Checks: tests/person_isolation_check.dart verifies plans, bounded frames,
alignment, compositing, clip duration and source preservation with synthetic
masks. tests/person_model_check.py executes the verified model on CPU and checks
the tensor contract; it does not establish visual accuracy on real people.
Android release compilation checks the native bridge and packaging.
See android/app/src/main/assets/mediapipe_NOTICE.txt and mediapipe_LICENSE.txt.
