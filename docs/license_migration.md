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

Candidate run 50860687333 succeeded after splitting ARM64: 78,710,831 bytes,
SHA-256 4bc686b6f088c12f94060a2d04230ca5f4e2b85eaeb34e0e703d6f8ce618738c.
Native OpenH264 configure evidence was found and the blocked flags were
not observed. This remains an experiment, not legal approval or feature
parity. Production ARM64 run 50860687615 measured 80,826,247 bytes.

Bundled Cairo and Amiri fonts are now tracked in docs/font_provenance.json,
including exact upstream blob identifiers and OFL 1.1 texts. The package
inventory includes their byte-level provenance and checks the copies inside
each built APK. Runtime font fetching is removed from the app and Arabic text
rendering; the obsolete direct google_fonts package has since been removed; see docs/dependency_license_review.md.

## Candidate encoder policy and runtime tests

All 17 previously identified x264 encoding callsites now delegate to one
internal policy. Production continues to emit the original x264 CRF/preset
and fixed-GOP options. The isolated candidate workflow explicitly compiles
with `WE_CUT_LGPL_CANDIDATE=true` and uses OpenH264 bitrate mode, frame
skipping disabled, with bounded provisional rate targets scaled to known
output edge and frame rate. Legacy paths with unknown dimensions assume
1920/30 solely for initial calibration; this is not equivalent to x264 CRF.
User-specified video bitrate remains explicit. VP9, MPEG-4 and all audio
encoders are unchanged. Internal grayscale mask archives use FFV1 in the
candidate, not lossy OpenH264, and production retains its existing format.

The native candidate QA executes two bitrate exports of a lossless motion
reference and requires at least 0.90 average SSIM, approximately 60 decoded
frames, audio sample count near 96,000, and original file SHA-256 unchanged.
It also exercises an effect, a crossfade, a proxy, and byte-identical
grayscale mask compression/decompression on Android itself. The results
are logged; no candidate APK or other artifact is uploaded. This is a
first runtime coverage subset, not full effects/audio/container parity,
4K validation, or physical-device performance data. No approval is granted
and the release compliance document remains unchanged.

FFmpeg OpenH264 option reference:
https://www.ffmpeg.org/doxygen/trunk/libopenh264enc_8c_source.html

## Expanded candidate QA and evidence

The new Android-only native harness checks every declared output container
(MP4, MOV, MKV, AVI, WebM, MP3, M4A, WAV and FLAC), with stream checks and
actual decoding. It covers layer composition, smart edits, multi-track timeline,
transitions, proxy, WE CUT mark, lossless mask round trip and mask composite.
Both stable and experimental workflows use the same two-run 1280x720/30 fps
motion reference at 5 Mbps, measuring total export time, file bytes, decoded
frame count and mean SSIM. This is a comparable fixture, not a controlled
physical ARM hardware or battery benchmark; no claim of faster encoding
or exact feature parity is made before results.

The exact candidate AAR POM and LICENSES/NOTICE are audited in the runner.
The publisher states that the 3.0.0 package uses com.antonkarpenko:ffmpeg-kit-full:2.3.0:
https://pub.dev/packages/ffmpeg_kit_flutter_new_full/versions/3.0.0/changelog
Missing attribution fails the isolated check. Cisco's patent FAQ
https://www.openh264.org/faq.html must be applied to the exact redistribution
mode before adopting OpenH264. The default Full GPL engine remains unchanged.


## 2026-12-21 — expanded QA result and open gates

- Stable [build and audit 50865691923](https://github.com/wesamhassa/-we-cut/actions/runs/50865691923):
  success, local ARM64 APK 81,457,559 bytes; publication skipped.
- Stable [Android visual QA 50865691798](https://github.com/wesamhassa/-we-cut/actions/runs/50865691798):
  success; 120 compared frames at 720p/30 fps, 5 Mbps; mean SSIM
  0.99835954, export times 2620 and 2533 ms, output duration 4011 ms
  and 2,524,705 bytes. The emulator used software fallback, not verified
  physical Android hardware acceleration.
- Earlier [isolated candidate runtime 50863950022](https://github.com/wesamhassa/-we-cut/actions/runs/50863950022):
  passed the smaller coverage set (1000/2500 kbps, 60 compared frames,
  mean SSIM 0.969049/0.971857 and 96,256 decoded audio samples).
- Expanded [isolated candidate 50865691843](https://github.com/wesamhassa/-we-cut/actions/runs/50865691843):
  ARM64 compilation and native evidence passed: 79,342,135 bytes,
  SHA-256 ee47224cc813ed43ed308a9e6a613aca9ba7f3a3a3d91bc83fde0ee6b23b1bc9.
  The Android runtime stage timed out after eight minutes with no
  intermediate test marker. The cause is unknown; no expanded parity,
  quality or speed result can be inferred. The harness now records
  numbered stages and elapsed time, bounds individual stalled stages to
  120 seconds and the suite to 720 seconds, and stops only the isolated
  emulator app on exit. QA-only native commands no longer use stdout
  as the null muxer target. Production behavior and codec remain unchanged.
- The expanded run's separate dependency audit passed its notice
  requirement, reporting 136 declared and 11 unresolved POM licenses.
  The exact candidate AAR was com.antonkarpenko:ffmpeg-kit-full:2.3.0.
  Its embedded NOTICE identified FFmpegKit 8.1.3 / FFmpeg n8.1.3,
  LGPL-3.0-or-later and build source
  https://github.com/sk3llo/ffmpeg-kit/tree/android-apple-8.1.3
  at commit e6cd910cd704. The x86_64 runtime startup log instead printed
  FFmpegKit 8.0.0. Reconcile wrapper and native version strings with the
  exact AAR binaries before any adoption. Notice presence is not proof
  of complete source provenance or redistribution compliance.
- Unresolved POM metadata: Guava failureaccess, guava, listenablefuture;
  protobuf-javalite; commons-io; four Flutter release embedding/ABI
  coordinates (same engine revision); tika-core; slf4j-api. Missing POM
  license metadata is not a finding that these libraries are unlicensed.
  Exact-version upstream license texts, attribution and native
  source/relinking and patent review remain open.

No change to release approval. The stable engine is retained until runtime
parity and distribution review are complete; no new APK is published.


## Candidate source-aware rate calibration, 2026-12-21

Only the experimental H.264 implicit-quality path now takes source coded
long edge and average frame rate from the first video stream. Selected
maximum edge cannot inflate the budget for a smaller input, and an
explicit video bitrate still wins. Unknown legacy graphs retain their
prior fallback. Example: the provisional CRF-23-equivalent target for a
640x360/30 fps input becomes 667 kbps instead of assuming a 1920/30
source (6000 kbps). These are rate targets, not guaranteed output size or
x264 quality equivalence. The Android candidate suite requires the
actual implicit-quality export to compare approximately 60 frames at
mean SSIM >= 0.90, in addition to the prior explicit rate and format
tests. No production x264 arguments are changed. The test must pass
before any candidate engine adoption.

License evidence now follows exact, uniquely cached Maven parent POM
coordinates for modules without a directly declared license, detects
cycles and ambiguous parent metadata, and records hashed embedded
JAR/AAR notice entries separately. The resulting inherited count is
distinct from a module's explicitly declared license. The previously
reported unresolved count remains historical until the next runner
audit. This cannot settle native source/version reconciliation,
provenance, patent or distribution obligations.


## 2026-12-21 — diagnosed candidate runtime blocker

[50871201431](https://github.com/wesamhassa/-we-cut/actions/runs/50871201431)
and [50872609956](https://github.com/wesamhassa/-we-cut/actions/runs/50872609956)
both reached the combined SmartEditPlan native graph, which stalled for
120 seconds. Earlier stages completed, including the explicit rates,
format decodes, 720p repeat benchmark, effect, transition, proxy and
layer command. The second run also reached and passed the source-aware
implicit-rate assertions before processing other formats. The cause of
the smart filter stall is not yet established. Candidate ARM64 compile
79,342,135 bytes; the package is not approved or published.

To reduce the risk of unbounded graph processing, SmartEditPlan now
uses one decode thread and at most two encode threads, plus a finite
audio padding and trim sample budget of 48 samples per millisecond
at 48 kHz. No filter, output duration setting, or editorial feature is
removed. Candidate tests check timeline, watermark and lossless masks
before smart filtering; partial evidence is logged without claiming a
pass. Separate balance, silent denoise, audio denoise, sharpen, combined,
stabilization/deflicker and chroma cases must pass independently. The
isolated smart FFmpeg test uses per-session native logs/progress to locate
a remaining hang. Candidate adoption is blocked until the whole suite passes.

Both updated inventories report 136 direct, 7 inherited and 4 unresolved
Maven POM declarations. The four share the Flutter engine revision
95122026668d749d712dbdb069255e7385e5029f; exact upstream engine
license and packaged notice evidence are audited separately. Maven
metadata is still incomplete; native FFmpeg wrapper version reconciliation,
source/relinking, codec obligations and distribution review remain open.

Local desktop regression of the bounded combined smart graph against a two-second FFV1 source with one second of audio produced 60 video frames, exactly 2.000 seconds of video and AAC, and 96,256 decoded mono samples. This verifies finite padding and duration on the host with x264; it does not prove the Android OpenH264 hang has been fixed.

### Native provenance and candidate notice preservation (2026-12-21)

The isolated candidate workflow now extracts the exact resolved
com.antonkarpenko:ffmpeg-kit-full:2.3.0 AAR's notice/license entries
into generated Android assets and rebuilds the candidate. It verifies
their hashes and provenance manifest inside the actual ARM64 and x86_64
APKs and records the AAR-to-APK hash mapping of each FFmpeg native
library, excluding the potentially shared libc++_shared.so. Missing
core/native entries or bundled notices fail the audit; differing hashes
are recorded for transform review, not assumed to prove source identity.
The earlier stable full-gpl:2.2.3 AAR had no embedded native notice
entries; the stable package is audited but not cleared for distribution.

The candidate's AAR notice names upstream FFmpeg n8.1.3 and wrapper
source revision e6cd910cd7043399bfdf9b1ddedfc034cf571cc8.
The exact upstream API distinguishes the wrapper getVersion() from
native getFFmpegVersion():
https://github.com/sk3llo/ffmpeg-kit/blob/e6cd910cd7043399bfdf9b1ddedfc034cf571cc8/android/ffmpeg-kit-android-lib/src/main/java/com/arthenica/ffmpegkit/FFmpegKitConfig.java
The earlier wrapper startup banner is not proof of the FFmpeg codec
version. Runtime QA now records the native version explicitly and requires
it to match the declared 8.1.3 release before adoption. This is a new
gate, not yet an observed pass. Source/relinking obligations, exact
native transforms, codec patent questions and complete distribution
review remain outstanding.

### Verified upstream filter availability and targeted candidate fixes (2026-12-21)

[Candidate run 50877325642](https://github.com/wesamhassa/-we-cut/actions/runs/50877325642)
observed native FFmpeg n8.1.3 and verified all 72 notices (672,371 raw
bytes) and nine FFmpeg native library hashes in each actual ARM64
and x86_64 APK against AAR
ddd0a2db9d5611bd28dd1a872f6bb54d501355f2e2416f1d7e2ccce21fa15354.
Watermark, timeline, lossless mask, person-composite, layers, proxy and
format stages produced positive partial evidence. The whole runtime
suite still failed at the smart balance graph, with native log
"No such filter: 'eq'". Upstream n8.1.3 configure declares eq, hqdn3d
and boxblur GPL-dependent:
https://github.com/FFmpeg/FFmpeg/blob/n8.1.3/configure

Experimental LGPL replacements are range-aware lutyuv for color
controls/presets, bounded-window nlmeans for spatial denoising and
gblur for aspect-ratio background blur. Stable paths retain their
original algorithms. These replacements preserve feature controls and
preset IDs, not guaranteed pixel equivalence to the old algorithms.
The capability parser accepts FFmpeg 7 three-column and FFmpeg 8
two-column filter flags. Candidate QA now requires filter inventory,
all 12 timed effects, 10 transitions, actual blurred resize, timed LUT
pixel isolation, synthetic noise reduction and all seven smart cases.
Host FFmpeg 7.1.6 validated the corresponding expressions on a
320x180/15 fps synthetic fixture (noise MSE 21.938945 before,
3.840288 after), not Android results or universal denoise quality.
Candidate ARM64 compact measurement will include preserved notice
assets and compare exact native, assets and DEX payloads; candidate
runtime is exercised using compact x86_64 packaging. No APK upload.
Adoption, physical-device verification and distribution approval
remain blocked pending evidence.

### Compact candidate result and complete QA evidence (2026-12-21)

[Run 50885696891](https://github.com/wesamhassa/-we-cut/actions/runs/50885696891/job/157068608300)
verified the same AAR SHA-256, nine exact matching FFmpeg libraries
and all 72 packaged notices in standard ARM64, compact ARM64 and compact
x86_64 APKs. The compact ARM64 package is 37,719,187 bytes, including
notices; size comparison matched all 126 native/assets/DEX entries
and 15 native libraries (SHA-256), and verified 16 KiB alignment.
The candidate graph passed through the last smart chroma decode and
reached stage 138, final report validation. CI received the pass marker
but parsed only 1,000 characters of its JSON and failed with
JSONDecodeError. Observed first two exports' SSIM were 0.9919865 and
0.9966449; the first direct 720p benchmark reported 0.9948924. These
are partial emulator data, not an accepted complete result.

The report is now transferred via the private debug-app file, SHA-256
checked, and validated with explicit metric and exact coverage assertions.
A new candidate visual entrypoint uses the selected H.264 encoder for
fixtures and confirms that the actual UI/export path works with compact
LGPL-candidate packaging. Both QA variants are built and installed in
the isolated runner. Only screenshots and report may be archived;
no APK is eligible for artifact publication. The source/relinking,
patent/distribution and real-device gates remain pending.

### Expose native license evidence without duplicating assets (2026-12-21)

The candidate's already preserved AAR notices are now exposed to the
standard application license registry through a lazy bounded Android
read-only channel. The reader verifies each manifest path, length and
SHA-256 and refuses caller arguments. Candidate runtime QA checks the
pinned AAR identity, 72 entries, 672,371 raw bytes, OpenH264 attribution
and complete registry entries. The stable build reports absence of
verified native notices rather than making a compliance claim.
These checks are pending actual Android execution. The owner deferred
the distribution strategy decision until after testing, so no release
approval fields or project license have been changed. Source/relinking
and patent/distribution review remain required.
