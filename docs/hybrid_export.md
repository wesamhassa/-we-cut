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

## WE CUT publishing mark
Professional video export defaults to the original WE CUT lower-right watermark
(18% frame width, constrained by height, 3.5% margins). The user can disable
it for clean exports or an already-branded source. The offline-generated PNG
requires no external font or image asset. The same PNG overlays the resized
frame via FFmpeg or Media3; a missing mark asset rejects the plan, and a native
result must confirm the requested overlay before it is accepted.

Legacy editors retain their unbranded working result; only the saved/shared
copy receives the mark, so iterative editing does not stack marks. The
legacy finalization requires a second high-quality video encode with audio
stream copy, preserving the container; this can cost time. Professional
export uses one encode. Audio/image export and preview/proxies are untouched.
An imported video already containing the mark cannot be detected reliably;
use professional export with the switch off when needed.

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

## Watermark preparation and comparable runtime evidence

The deterministic original PNG is now generated off the main Dart isolate and
cached in memory. Simultaneous exports share the rasterization, not temporary
files; public PNG calls return defensive copies. This removes repeated CPU
rasterization and keeps first preparation from blocking the UI isolate. Color,
geometry, encoded content and default visibility have not been changed.
A regression test checks concurrent writes, mutation resistance and warm
cache timing, in addition to existing actual FFmpeg watermark tests.

A shared Android benchmark uses the same 720p 30 FPS/4s motion fixture, 5 Mbps
explicit video bitrate and two repeats for stable x264 and candidate OpenH264.
It logs total time, decoded frame count, SSIM and size. Emulator comparison
is informative but not a physical-device performance guarantee.

Local desktop FFmpeg validation of the aligned 120-frame benchmark on 2026-12-21: mean SSIM 0.998365, 2,525,078 bytes at the tested x264 rate. This host run is not an Android or OpenH264 measured result.


## 2026-12-21 — compact packaging and route comparison experiment

The delivered **test-only** ARM64 binary (SHA-256
18d68e9d90cd44ef95780c5224b643fab664f9c75f2ad79930e2c683f75ead06)
was inspected locally without publishing or downloading another APK.
Its ZIP size is 81,457,575 bytes; stored FFmpeg libraries 42,792,680,
Flutter engine and AOT code 19,605,144, MediaPipe JNI 14,340,440,
other native 1,444,424, compressed assets 1,119,074 and DEX 1,681,222 bytes.
Raw DEFLATE level 6 of its 78,182,688 stored native bytes yielded
35,990,978 bytes in a local compression simulation. Gross projected
download savings 42,191,710 bytes (roughly 39,265,865 bytes remaining
before APK overhead differences). This was **not** a signed compact APK.
The installed compact APK plus extracted native bytes can be larger,
and startup/install behavior is not established.

The development-push-only build now measures a second, independently
signed ARM64 package using Android's legacy compressed native packaging,
after the standard package has passed build and inventory checks.
It requires the exact native, asset and DEX entry hashes to match,
checks 64-bit ELF compatibility and signature verification, and records
compressed bytes and the estimated extracted native footprint. The
temporary Gradle change and APKs are discarded; no upload or release
configuration change. Adoption requires install/startup, physical
device footprint and performance comparison. Android recommends
uncompressed modern native packaging for installation/launch efficiency:
https://developer.android.com/guide/practices/page-sizes
https://developer.android.com/build/releases/agp-4-2-0-release-notes

A local desktop FFmpeg repeat test used the same 720p/30 4-second moving
reference and explicit 5 Mbps x264 output:
2 threads 655/679 ms, SSIM 0.9983650, 2,525,078 bytes;
4 threads 666/639 ms, SSIM 0.9983753, 2,529,707 bytes. The small,
non-controlled timing difference does not justify raising device thread
budgets. Retain the conservative 1/2-thread production policy.

Android visual QA now adds compatible AVC/AAC 720p and 1080p motion
sources, compares the automatic and forced-software route at identical
settings, requires 119–121 compared frames, mean SSIM >= 0.90,
decoded 48 kHz mono sample count within 4800 of 192,000, duration and
source integrity. Reports identify the actual selected engine instead
of labeling an automatic FFmpeg fallback as hardware acceleration.
New results remain pending until CI finishes; physical ARM devices are
still required before making acceleration, power or quality promises.

Reconfirmed stable build [50871201458](https://github.com/wesamhassa/-we-cut/actions/runs/50871201458) completed successfully: ARM64 81,457,559 bytes, ARMv7 103,010,665 bytes, x86_64 75,100,241 bytes. Original watermark, split compatibility and dependency audits passed. APK upload was skipped. This predates the compact-package experiment.


## 2026-12-21 — packaging trial correction and verified runtime baseline

[Stable build 50872610081](https://github.com/wesamhassa/-we-cut/actions/runs/50872610081)
compiled all standard ABI packages and passed normal audits:
ARM64 81,457,559 bytes; ARMv7 103,010,665; x86_64 75,165,777.
The development-only compact step failed **before building**: the generated
Gradle project has two `android { }` blocks because MediaPipe adds an
Android resources block. No compressed APK size was measured in that run.
The corrected helper appends a separate supported DSL block in the
temporary build, refuses an existing packaging override, and is
regression-tested against multiple Android blocks. Release configuration
remains standard; no APK upload.

[Stable Android runtime 50872609916](https://github.com/wesamhassa/-we-cut/actions/runs/50872609916)
passed every smoke/visual check. Moving AVC/AAC 4-second fixtures:

| Resolution | Route requested | Actual route | elapsed ms | mean SSIM | frames | decoded mono samples | output bytes |
|---|---|---|---:|---:|---:|---:|---:|
|720p|software|FFmpeg|2023|0.9986017417|120|192512|2480863|
|720p|automatic|FFmpeg fallback|2047|0.9986017417|120|192512|2480863|
|1080p|software|FFmpeg|3944|0.9976987083|120|192512|4059608|
|1080p|automatic|FFmpeg fallback|3956|0.9976987083|120|192512|4059608|

The emulator provides no verified real hardware acceleration gain.
The visual QA workflow now has independent standard and compact x86_64
debug jobs, verifies actual native ZIP method, records install time,
startup output and code-directory storage if readable, and runs identical
watermark, Arabic, quality, audio and original-source assertions.
These are emulator metrics, not physical ARM device certification.
Only screenshots/reports (never APKs) may be uploaded by this QA workflow.
Adoption also requires the separately signed ARM64 compact trial to pass
byte-identical payload comparison and strict compatibility checks.

### Follow-up: SDK download failures and compact QA (2026-12-21)

The standard x86_64 runtime job in [run 50875482412](https://github.com/wesamhassa/-we-cut/actions/runs/50875482412/job/157033153158)
failed during the NDK 28.2.13676358 download (Premature EOF), before app
execution. The compact debug job ([157033152540](https://github.com/wesamhassa/-we-cut/actions/runs/50875482412/job/157033152540))
successfully built an 82,851,577-byte x86_64 debug APK with all 13 native
libraries compressed (89,716,192 bytes uncompressed native payload).
The emulator download then failed (Premature EOF / ADB connection
refused), before installation. This is a build/compression result, not
runtime success or the measured ARM64 release size. CI now preflights
the exact NDK and emulator/image prerequisites with bounded download
retries and verifies the expected installed files. Fixture tests exercise
success, transient failure, persistent failure and incomplete downloads.
The compact trial remains isolated; release packaging is unchanged.

### Verified compact stable build and emulator runtime (2026-12-21)

[Build 50877325668](https://github.com/wesamhassa/-we-cut/actions/runs/50877325668)
reproduced signed development ARM64 APK sizes: standard 81,457,559 bytes,
compact 39,150,459 bytes (51.94% fewer download bytes). All 15 native
libraries and 53 native/asset/DEX payload entries matched by SHA-256; the
strict APK compatibility and signature checks passed.

[Runtime matrix 50877325563](https://github.com/wesamhassa/-we-cut/actions/runs/50877325563)
passed both standard and compact x86_64 debug variants, including
the Arabic/watermark and audio/video quality checks. SSIM was identical
in both variants: 0.9986017416666668 (720p) and 0.9976987083333332
(1080p). Install time was 9241/10070 ms (standard/compact); app start
reported 9133/6423 ms respectively. Software export elapsed times
at 720p were 2606/1539 ms, and at 1080p 4754/3283 ms. These separate
emulator runs do not establish a causal speedup or real-device parity.
The installed code directory size was not readable. Estimated compact
APK plus extracted native payload is 117,333,147 bytes, not a measured
phone footprint. Compact is the preferred download-size candidate
pending final engine approval and physical ARM64 runtime checks.

### Smaller candidate build and final report transport (2026-12-21)

[Candidate build 50885696891](https://github.com/wesamhassa/-we-cut/actions/runs/50885696891/job/157068608300)
measured signed development ARM64 candidate APK 79,600,235 bytes
standard versus 37,719,187 bytes compact (52.614% download reduction).
All 15 native libraries and 126 native/asset/DEX payload entries matched
by SHA-256; the strict 16 KiB package checks passed, and all 72 exact
FFmpeg AAR notice files remained packaged. The estimated compact APK plus
extracted native payload is 113,778,203 bytes (not measured device use).
The corresponding stable [build 50885696841](https://github.com/wesamhassa/-we-cut/actions/runs/50885696841)
measured 39,151,719 bytes compact, and both x86_64 stable runtime variants
[50885696892](https://github.com/wesamhassa/-we-cut/actions/runs/50885696892)
passed again. The candidate reached final report validation but the
logcat report was truncated at 1,000 characters, raising a JSON parse
error in CI after the test's pass marker. Do not mark that workflow
successful or infer missing metrics from the truncated JSON.

The candidate now writes a flushed and atomically renamed private JSON
report, with a short SHA-256 marker. Runner clears stale reports, retrieves
the file using run-as on the isolated debug APK, verifies its digest
and validates all required metrics/feature sets. Local watchdog fixtures
cover a report larger than 4 KiB, integrity, syntax, missing cases,
retrieval failure and timeouts. A second separately built compressed
candidate test APK exercises the real home/export UI, Arabic overlays,
landscape/portrait watermark, cancellation, 720p/1080p route comparisons
and audio/frames, with only visual evidence eligible for artifact upload.
Both APKs are removed from runner output; physical ARM device QA and
distribution approval remain required.

### Transient repository build failure and bounded retry (2026-12-21)

The standard x86_64 job [157079313043](https://github.com/wesamhassa/-we-cut/actions/runs/50888783759/job/157079313043)
failed before APK generation when Maven Central responded HTTP 429 to
resolution of Kotlin Gradle plugins BOM 2.2.20. Flutter's built-in
quick retry hit the same rate limit. This is a dependency transport
failure, not evidence of an app regression. All APK build invocations
now pass through a bounded three-attempt CI wrapper, retrying only a
recognized transient failure in a dependency-resolution context and
preserving the exact build arguments and final exit status. Compiler
errors, missing artifacts, unrelated errors and cancellation are not
retried. Nine deterministic host fixtures passed. No dependencies,
release eligibility, signing or upload rules were changed.


### Native 1080p/4K export gate and conservative SDR optimization (2026-12-21)

The preceding isolated candidate run
[50888781199](https://github.com/wesamhassa/-we-cut/actions/runs/50888781199/job/157079296461)
passed candidate runtime, full effect/transition compatibility, visual evidence
and license metadata audit. Its compact signed development ARM64 package was
37,719,187 bytes, compared with 39,151,719 bytes for the preceding successful
[stable compact build](https://github.com/wesamhassa/-we-cut/actions/runs/50888781271/job/157079297116).
The candidate's unbranded 1080p/30 four-second AVC fixture gave mean SSIM
0.994130075, 2742 ms forced FFmpeg versus 2822 ms automatic (FFmpeg fallback).
Neither result establishes physical-device hardware speed, licensing clearance
or final package size. Distribution decision remains deferred.

For the new high-resolution gate, both the stable/compact and isolated
candidate visual runners exercise real 1920x1080/30 (4 seconds) and
3840x2160/30 (2 seconds) motion/audio exports with the original WE CUT
watermark, forced software and automatic routes. Require exact geometry and
frame count, native-size per-frame comparisons over the motion region, mean
SSIM >= 0.90 and minimum frame SSIM >= 0.85, decoded audio duration, progress
monotonicity, fast-start MP4, proportional logo ink at three times, source
streaming digest and cancellation during active 4K encoding with no new
export file left behind. Record route, elapsed time, output bytes, and an
optional process-lifetime RSS high-water mark (not per-job or phone RAM).
High-resolution test evidence is mandatory; no APK artifact is published and
the existing low-resolution, native graph and license tests are retained.

The software path can now blend the original logo directly in the final
8-bit YUV420 format on explicitly tagged limited-range BT.709 SDR sources
with a long edge of at least 1920 pixels. Unknown, HDR, full-range, RGB,
non-BT.709 and low-resolution sources retain the original automatic-format
graph. A single optional probe is shared with candidate bitrate calibration;
a failed optional probe retains the original graph. No encoder option,
resolution, artwork, codec, dependency, or packaging payload is removed.
Pre-cancelled jobs skip source/storage I/O; invalid native fast-start output
skips a redundant media probe before fallback.

Local Linux FFmpeg 7.1.6/x264 experiment, 60 frames, two repetitions per
format route, identical generated approximated logo artwork and consistent
tagged BT.709 motion/audio inputs. These are **host filter experiments only**,
not Android tests and not tests of the application's exact generated PNG:

| Resolution | Original auto-format mean time | Direct YUV420 mean time | SSIM original/direct (motion region) |
|---|---:|---:|---:|
| 1080p | 0.694 s | 0.613 s | 0.994105 / 0.999476 |
| UHD 4K | 2.437 s | 2.018 s | 0.993990 / 0.999316 |

The fixture applies frame-level setparams as well as encoder color options:
ffprobe confirmed all five required color/pixel tags. Three sampled frames
per route confirmed the logo was in the same corner; Android CI must independently
measure the true generated logo and confirm all route/quality assertions.
The validation gate's host fixture checks accept three valid reports and
reject 16 corrupt/incomplete cases. Current production Android build/size
and the new 4K results are pending; previous stable build was blocked by
repeated Maven Central HTTP 429 even after bounded retries. Do not select a
final package until the new CI gates, real-device verification and owner
license/distribution decisions are complete.


### Full Android UHD gate confirmed; preferred compact candidate (2026-12-21)

The complete [isolated candidate run 50892162898](https://github.com/wesamhassa/-we-cut/actions/runs/50892162898/job/157090966628)
succeeded, including real native graph/effect/transition tests, watermark,
license metadata/notices, 1080p/4K visual QA, cancellation and cleanup.
The [stable runtime matrix 50892162992](https://github.com/wesamhassa/-we-cut/actions/runs/50892162992)
also verified both packaging modes. Its matching
[ARM64 package measurement](https://github.com/wesamhassa/-we-cut/actions/runs/50892162922/job/157090966341)
succeeded. Size is the signed **development ARM64 download** only:

| Engine / packaging | Signed ARM64 bytes | UHD 4K SSIM (mean/minimum, software) | 4K decoded video frames |
|---|---:|---:|---:|
| Stable x264, compact | 39,153,959 | 0.983307 / 0.982515 | 60/60 |
| Isolated OpenH264, compact | 37,722,039 | 0.982170 / 0.981219 | 60/60 |

The compact candidate is the preferred **technical testing target** for the
smallest currently measured download: 1,431,920 bytes smaller than stable
compact, 52.6106% smaller than its own 79,600,235-byte uncompressed baseline.
All 15 native libraries and 126 compared asset/DEX/native payload entries
were byte-identical between both packaging modes of that same candidate.
Estimated candidate package plus extracted native bytes was 113,781,055,
not an installed footprint measurement. Stable remains the reference fallback.
These comparative SSIM values come from the prior tests' separately encoded
references and cannot establish exact cross-encoder equivalence. Automatic
routes fell back to FFmpeg on the emulator; no real hardware speed claim.
Final package approval still requires physical ARM64 device evidence, extended
QA and the owner's deferred license/distribution decision; no release flag
or compliance approval changed, and no APK was published.

The candidate's 4K software and automatic routes took 4725 / 4499 ms for
2.005 s; stable compact took 6403 / 5886 ms. Both decoded 96,256 audio
samples, all 60 frames and verified the original watermark at all three time
samples; active 4K cancellation removed the incomplete export. The 4K x264
process lifetime high-water mark was about 1.0 GiB **before** the export
started, largely contaminated by native fixture generation; it is not proof
of per-export usage.

To improve stability on memory-constrained devices, a source-resolution-aware
thread budget keeps a single FFmpeg decoder/encoder thread at source long
edges above 1920 pixels (or unknown input size) when available memory is
unknown or below 1.5 GiB, and retains the existing two-thread balanced profile
when feasible. Known HD inputs retain the regular profile. Existing economy
rules still apply. This changes no output resolution, bitrate, codec, frame
rate, effects or watermark settings. The optional source probe is reused
with the SDR/rate calibration paths; if probing fails the thread decision is
conservative. It is a heuristic, not a guarantee against OOM.

Local host FFmpeg/x264 4K two-second comparison with two repeats per setting:
two threads mean sampled process peak 1,178,488 KiB, mean time 2.274 s;
one thread mean peak 997,838 KiB (approximately 15.3% lower), mean time
3.911 s. Motion-region SSIM 0.999316 versus 0.999312, both retained
60/60 frames, AAC and all three sampled logo regions. This host test used
approximate test artwork and is not an Android device RAM or speed result.
The one-thread tradeoff is deliberately limited to memory-constrained inputs.

The extended QA generates the same explicitly tagged H.264/AAC source with
the same host recipe before the Android test, verifies its geometry and exact
frame count, then transfers only synthetic fixtures into the debuggable app's
private QA directory. Input SHA-256 is verified before transfer, after
transfer, during validation and after export. Compare cross-engine numbers
only when the reported source digests match. UHD is extended to six seconds
(180 frames, 288,000 expected audio samples); 1080p remains four seconds.
Sample current process VmRSS every 200 ms during export and record actual
software thread budget, separately from lifetime VmHWM; the samples are
optional on restricted devices and not a system-wide memory measurement.
The CI-only fixtures never enter an APK or published artifact. Local Python
report validation accepted four valid and rejected 22 invalid cases; mock ADB
transport accepted an exact binary transfer and rejected both host and transfer
corruption. Two local fixture generations produced identical SHA-256 values.
Latest extended Android runs must complete before final acceptance.


### Six-second UHD baseline verified; relative quality/audio adoption gate (2026-12-21)

The [extended stable matrix 50895245824](https://github.com/wesamhassa/-we-cut/actions/runs/50895245824)
passed in **both** standard and compact packaging on the common host fixtures.
The two modes reported identical fixture SHA-256 for each resolution
(1080p `8590d108d37df1830e07f285ee69d62b67c204f405201dd33cd822b8bd59f8ff`,
4K `f0bce59eb6eaba9e8dbbd3a0abf8f3780a380c11b51374ad88200980f425c64f`)
and identical visual scores. On compact, the 4K/30 six-second software and
automatic routes both decoded 180/180 frames and 288,768 mono PCM samples
with mean SSIM 0.9831809111 and minimum frame SSIM 0.982336; 1080p
decoded 120/120 frames and mean SSIM 0.9831738. The logo was present at
all sampled frames and active cancellation/source preservation passed.
Both routes were FFmpeg fallback on emulator; one thread was selected
by the actual resource policy. Sampled compact process RSS during 4K
was 909,704 / 918,256 KiB, independent of fixture generation, with
20,693 / 20,327 ms elapsed. These are sampled process memory, not
physical-device or total system resource measurements.

The [matching build 50895245895](https://github.com/wesamhassa/-we-cut/actions/runs/50895245895/job/157101441748)
passed native ABI/signing and package checks; stable ARM64 compact download
39,154,523 bytes vs 81,457,559 standard, all 15 native libraries and 53
compared payload entries identical. The extended candidate run
[50895245825](https://github.com/wesamhassa/-we-cut/actions/runs/50895245825)
was still running when this record was written. The previous 37,722,039-byte
candidate remains a provisional technical preference, not a final approval.

Before preferring the smaller package across engines, the new read-only
`scripts/compare_verified_export_candidates.py` requires two successful
compact Android reports and two compact ARM64 size reports from the same
commit, verified notice registries, identity of fixture hashes, and the
existing per-resolution quality/cancellation gates. Relative mean SSIM drop
must be <= 0.005 and minimum-frame drop <= 0.010 for both forced and automatic
routes; these are provisional engineering tolerances, not a perceptual
equivalence claim. Any larger drop retains stable as the technical reference.
The comparator cannot set release approval and does not upload or modify an
APK. Reports now record the checked-out commit and verified packaging mode;
package comparison output records the GitHub commit.

High-resolution QA now measures an actual 440 Hz signal in the central
half-second of the decoded known AAC test audio, with phase-independent tone
energy >= 95% and RMS gain within 95–105% of the decoded source. This catches
silent, wrong-frequency or severely attenuated outputs even when audio tracks
and sample counts look correct. Local host FFmpeg re-encoding of the shared
AAC fixtures measured tone energy 0.9999986 and RMS ratio 1.0000196.
A Python report gate accepted four and rejected 26 cases; candidate comparator
accepted four valid selections and rejected ten invalid evidence combinations.
The pure Dart detector tests and newly strengthened Android gates run in CI,
not locally. No source feature, encoder setting, signing approval, distribution
decision or release gate changed.
