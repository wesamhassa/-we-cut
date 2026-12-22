# Android runtime and visual QA

The development-only emulator workflow builds a debug test entrypoint locally
in the runner and installs it solely on its isolated Android 35 x86-64 emulator.
No APK is published, uploaded as an artifact, or downloaded. It uploads only
four synthetic screenshots (home, professional export, watermark and Arabic
text frame) and a JSON QA report when successful.

The test generates landscape and portrait black clips with a 440 Hz audio
track, executes the *bundled Android FFmpeg* and automatic hybrid export,
decodes multiple output frames, verifies actual visible logo placement,
geometry, source hashes, track presence, completion progress and clean
export. It also checks pre-cancellation and Arabic text compositing with
the bundled fonts while the emulator's Wi-Fi/data connections are disabled.
The app's actual home/export widgets are used with the production theme.

The emulator does not establish hardware-accelerated throughput, thermal
behavior, or physical-device support. A real ARM64 phone and physical-device
QA remain mandatory before final release. Timings are labeled emulator-only.
No production data, network credentials, user media, or APK are uploaded.

## Visual review 2026-12-21

Run 50862533201 passed all four Android export cases; hardware was attempted
in the two auto cases, but FFmpeg fallback produced the verified results.
All 12 sampled watermark frames contained the mark. Source bytes, clean
output, cancellation and offline Arabic rendering passed. The four actual
PNG screenshots and JSON report are in the visual-only artifact 17464926831.
Build 50862533016 passed (ARM64 81,457,491 bytes), without an APK artifact.

Visual inspection of the actual Arabic text frame identified an aspect
distortion overlooked by the original ink-presence check. The new graph
uses the rendered PNG's exact pixel ratio, caps both width and height,
and positions text using proportional margins. The Android test now rejects
distorted text in both orientations. A separate real desktop FFmpeg test
checks the 6:1 test image at 1280x720, 720x1280 and 1920x240.
The updated Android visual run must pass before this fix is called verified.
