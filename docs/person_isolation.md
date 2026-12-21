# Person isolation (development branch)

The Android implementation uses MediaPipe Tasks Vision 0.10.26 and the
unmodified Apache-2.0 selfie square model, downloaded and checksum-verified by
scripts/prepare_person_model.py. No videos or masks are uploaded.

The repository intentionally generates the Flutter Android Gradle project:
1. flutter create --platforms=android --project-name we_cut --org com.wecut .
2. Follow the Android minimum SDK and manifest setup in .github/workflows/android-build.yml.
3. python3 scripts/prepare_person_model.py
4. flutter pub get
5. flutter analyze / build as appropriate.

## Bounded long-video processing

The studio exports the **selected** interval of up to 10 minutes, with a
6-second preview. A longer source can be edited by choosing a different
interval. It processes adjacent 8-second chunks; a final tail shorter than
0.5 seconds is merged into the preceding chunk to avoid fragile end seeks.
The chunk boundaries are exact multiples of all supported inference rates.

| Mode | Model-frame long edge | Samples/sec | FFmpeg encoder threads |
| --- | --- | --- | --- |
| Economy | 192 | 10 | 2 |
| Balanced | 256 | 15 | 2 |
| Detail | 256 | 30 | 4 |

Low-RAM or battery-saver devices default to economy, which the user may
override. Model inference uses CPU. The masks are refined in native code, then
compressed losslessly as full-range H.264 grayscale archives. Each batch's
raw RGB and raw masks are deleted immediately after the next safe stage.
The final pass reads a relative-path ffconcat manifest, applies ALL masks to
the selected source interval and encodes video/audio once, preserving a single
audio timeline across boundaries. Output remains up to 1920 pixels long edge
at 30 fps; mask sampling remains mode-dependent.

For a square eight-second batch, the raw RGB + grayscale allocation upper
bound is 30 MiB in balanced mode (compared with 112.5 MiB for 30 seconds in
the previous implementation) and 11.25 MiB in economy mode. The short-tail
merging exception may increase an individual batch to less than 8.5 seconds.
These values describe temporary raw-file bytes, not process RAM or total
storage. Compressed masks and the final output require additional space.
Free storage is checked before each batch and before final output, with a
reserve; it is not a guarantee against later disk exhaustion. On Android 10+
critical thermal status stops processing rather than continuing at that
temperature. Raw batch files are cleaned after normal failure or cancellation; completed lossless mask archives remain in private app documents for resumption. Force-stopping can leave raw cache files for Android to reclaim. No originals are deleted.

Use Recovery in the video panel to resume a saved job. The selected interval, settings, model revision, source video and replacement-image SHA-256, and archive size/digest are checked before reuse. Only a verified contiguous prefix is retained; a damaged batch and all later batches are regenerated. The final video/audio pass restarts, rather than storing a partially encoded output. A successful local render clears the archives; users can explicitly discard a job without deleting original media. Preview does not create durable checkpoints. See recovery.md for limitations.

This is still texture/person segmentation, not identity recognition. Prominent
people may be grouped; fine hair, occlusions, VFR/fast motion and low light may
affect mask alignment. Temporal edge smoothing resets at each chunk.
Battery and real-device memory/thermal performance are not benchmarked.

Checks: tests/person_isolation_check.dart covers the selected-interval plan
and synthetic mask compositing. tests/person_batch_check.dart checks frame
counts, short tails, budget bounds, compressed-mask roundtrip byte equality,
multi-batch mask timing, output duration and audio continuity. The real-model
CPU tensor check remains in tests/person_model_check.py; Android compilation
checks bridge compatibility. Real-world segmentation quality needs device QA.
Model notices are in android/app/src/main/assets/mediapipe_NOTICE.txt and
mediapipe_LICENSE.txt.
