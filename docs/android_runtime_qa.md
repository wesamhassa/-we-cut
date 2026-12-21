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
