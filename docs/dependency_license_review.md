# WE CUT — Dependency and distribution review (2026-12-21)

## Verified previous development build
Commit aa84fd430996f6960ec21c6ae67e33c912b47190; run 50818425432.
Android minSdk 24, targetSdk 36; APK 252 MB (universal, internal CI only).
Native ABI counts arm64-v8a 15, armeabi-v7a 22, x86_64 14. Static
64-bit ELF and ZIP 16 KiB alignment check passed; Android Debug certificate
verified. This is not production signing or device certification. Upload
was skipped. No merge or APK delivery.

## Known components and evidence
| Component | Declared/effective license or issue | Evidence |
|---|---|---|
| ffmpeg_kit_flutter_new 4.7.2 (previous resolution) | Wrapper lists LGPL-3.0; Full GPL native distribution includes x264, x265, xvidcore, vid.stab. Do not treat wrapper's license as the binary's license. | https://pub.dev/packages/ffmpeg_kit_flutter_new/versions/4.7.2 and https://pub.dev/packages/ffmpeg_kit_flutter_new/versions/4.7.2/license |
| FFmpeg | LGPL base; enable GPL components => GPL applies to FFmpeg build. Source, notices, linking and other obligations require exact configuration and distribution review. | https://ffmpeg.org/legal.html |
| MediaPipe tasks-vision 0.10.26 | Apache-2.0 upstream; verify Android transitive libraries and notices individually. | https://github.com/google-ai-edge/mediapipe/blob/master/LICENSE |
| Selfie Segmenter model | Model card Apache-2.0; SHA-256 pinned in scripts/prepare_person_model.py. | https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Square |
| google_fonts Flutter package | BSD license declared by publisher; separate from the font files. | https://pub.dev/packages/google_fonts/license |
| Cairo & Amiri | SIL OFL per upstream metadata; include copyright/license when distributing font files. Current runtime fetching and asset/notice inclusion still require review. | https://github.com/google/fonts/blob/main/ofl/cairo/OFL.txt ; https://github.com/google/fonts/blob/main/ofl/amiri/METADATA.pb |
| Other Dart/Flutter plugins and Android dependencies | Review exact resolved versions, license and notices rather than assume uniform licensing. | CI inventory |
| Content, service endpoints, effects/presets | Verify original creation or permission; avoid proprietary Filmora/Audacity assets or interface reproduction. | Project source review required |

## Distribution decision — unresolved, release BLOCKED
Do not select a license for the owner's project without approval. GPL-compatible
distribution requires verifying the exact applicable terms, retaining license
and notices, providing corresponding source and build instructions as required,
and assessing any other rights (including patent/licensing issues). A closed
source strategy requires replacing the Full GPL engine and its x264 encodes
with an audited compatible engine/encoder; simply swapping package names is
not sufficient. Preserve preview/export/codec quality with regression tests.
Neither path is legal clearance; get qualified review before publication.

## Automated evidence
`scripts/audit_dependency_inventory.py` collects resolved Dart packages,
license/notice filename and SHA-256 evidence from actual package directories,
Android Gradle dependency tree lines, hashes of every native library inside
the built APK, lockfile hash and verified model hash. It prints the inventory
to CI logs only and saves it in temporary runner storage. No APK upload.
The package-license screen uses Flutter's standard license registry, which
does **not** guarantee completeness of native/asset notices. Gradle graph text
is not a complete native SBOM; static linked libraries, POMs, licenses,
corresponding source and security advisories require review.

Final release requires a tracked pubspec.lock and enforced hosted package
content hashes (https://dart.dev/tools/pub/packages), an explicit reviewed
distribution strategy, evidence for license/source/assets/security/device QA,
a matching dependency inventory digest, strict alignment and production
signing. Review status defaults to pending. All pending items remain release
blockers, not silently accepted. A changed inventory invalidates approval.

## 2026-12-21 — Native artifact evidence and patent review

The actual production build 50862533016 resolved
`com.antonkarpenko:ffmpeg-kit-full-gpl:2.2.3` and Dart wrapper
`ffmpeg_kit_flutter_new:4.7.2`; the publisher documents the isolated
Full candidate 3.0.0 as resolving `com.antonkarpenko:ffmpeg-kit-full:2.3.0`.
The latter publisher's changelog explicitly describes AAR LICENSES/NOTICE
metadata and OpenH264; the new workflow verifies the exact local AAR instead
of assuming that its documentation applies to the binary actually built.
Source: https://pub.dev/packages/ffmpeg_kit_flutter_new_full/versions/3.0.0/changelog

New read-only audit captures selected Maven coordinates (after version
selection), cached POM SHA-256/license declarations/SCM URLs and unresolved
license metadata, exact FFmpeg AAR hashes, license/notice filenames and
SHA-256, and bounded notice text. Candidate review rejects missing expected
AAR, multiple competing AARs, or missing OpenH264/NOTICE evidence. Production
includes the evidence in its exact inventory digest. POM declarations and
AAR notices are evidence, not proof of complete license compliance or
proof that notices are packaged with the APK.

OpenH264 source has the upstream BSD terms:
https://github.com/cisco/openh264/blob/master/LICENSE
Cisco's official FAQ distinguishes source-built/distributed implementations
from the separate Cisco-distributed binary subject to its patent-pool
conditions: https://www.openh264.org/faq.html
Do not assume a statically compiled third-party FFmpeg/OpenH264 binary is
covered by Cisco's patent arrangement. A qualified reviewer must assess the
actual distribution and jurisdiction; the same review must address use of
platform encoders and all other codecs. FFmpeg's legal checklist:
https://ffmpeg.org/legal.html

Cairo and Amiri are now bundled with original OFL notices and SHA-verified
source provenance. The obsolete google_fonts direct dependency was removed
from pubspec.yaml and pubspec.lock; all other package versions are retained.
The prior 120-package graph established that its dependencies are still
needed by other plugins. Enforced lockfile CI must confirm that graph.
The existing release_compliance.json is intentionally unchanged and pending.
Before final approval, match corresponding source and build recipes to each
native binary, license notices to APK inclusion, review unresolved Maven
licenses and security advisories, decide distribution model with owner,
and verify production signing and real device QA.


## Parent-POM evidence follow-up (2026-12-21)

The last candidate audit found 136 direct POM declarations and 11
unresolved coordinates. The updated read-only scanner attempts exact
cached parent-POM inheritance and separately inventories embedded
JAR/AAR license and notice hashes. It rejects ambiguous cached parent
versions and never infers an SPDX identifier from filenames. New
counts depend on the next CI dependency cache. The pending release
compliance gate and owner/qualified-review requirements are unchanged.


## Exact Flutter engine evidence, 2026-12-21

The stable [50872610081](https://github.com/wesamhassa/-we-cut/actions/runs/50872610081)
and candidate [50872609956](https://github.com/wesamhassa/-we-cut/actions/runs/50872609956)
audits now report 136 directly declared, 7 inherited, 4 unresolved Maven
POM licenses. The unresolved coordinates are four official Flutter
artifacts (arm64_v8a_release, armeabi_v7a_release, x86_64_release and
flutter_embedding_release), all at
1.0.0-95122026668d749d712dbdb069255e7385e5029f.

The exact upstream revision was verified against the official Flutter
repository, including its engine license (Git blob
c6823b81eb845db89cee59cbbc7ee0b0b63d86ec):
https://github.com/flutter/flutter/blob/95122026668d749d712dbdb069255e7385e5029f/engine/src/flutter/LICENSE
The exact text is preserved at docs/licenses/flutter-engine-95122026668/LICENSE
(SHA-256 89519eca6f7b9529b35bdddd623a58c3af06a88c458dbd6531ddb4675acf75a9).
It was verified as fully present, whitespace normalized, in the earlier
locally inspected test APK's gzip-compressed
assets/flutter_assets/NOTICES.Z (SHA-256
ee1123faf709776ae7584a2167b23181f1fe021b2eeafe9b05f70d4d271e2cb4,
1,460,626 decompressed bytes). Flutter, Dart and Skia attribution
markers were present. The new CI gate matches all four resolved
coordinates to the pinned engine revision and verifies the exact source
license in the notices of actual built APKs. This is stronger provenance
evidence, not a change to the four unresolved POM statuses and not a
complete license audit of the precompiled engine or patent clearance.
Release approval remains pending.

### Follow-up native evidence gate (2026-12-21)

The exact resolved stable AAR and isolated candidate AAR are now
audited against native libraries actually packaged in the ABI APKs.
The candidate additionally preserves the AAR notices in generated
assets, verifying the individual content hashes and provenance in
the ARM64 and x86_64 packages. The fixture suite validates missing,
altered and unsafe entries. Stable full-gpl:2.2.3 did not expose
embedded native notices in the earlier AAR audit. The additional
evidence does not change any compliance approval flag, resolve the
four incomplete Maven POM declarations, establish source/relinking
compliance, or clear third-party codec/patent obligations. Review the
new CI evidence before release; no APK is published by these tests.

### Native AAR evidence observed (2026-12-21)

Candidate [job 157039537518](https://github.com/wesamhassa/-we-cut/actions/runs/50877325642/job/157039537518)
verified 72 exact AAR notice entries (672,371 bytes raw) packaged in
both ARM64 release and x86_64 debug APKs, and nine FFmpeg native library
hashes identical per ABI. Native API returned n8.1.3, matching the
notice's stated FFmpeg version. No change to the release compliance
approval flags: source/relinking, redistribution/patent review and
four unresolved Maven POM declarations remain open. The candidate
runtime failed on a GPL-dependent filter; this is a functionality
blocker, not proof of license noncompliance or compliance.

### Candidate size and provenance follow-up (2026-12-21)

Run 50885696891 independently reproduced the exact FFmpeg AAR identity
and verified 72 bundled notices and nine identical FFmpeg native files
per ABI in all three inspected candidate packages. The compact ARM64
package (37,719,187 bytes) passed native alignment and identical payload
comparison against the uncompressed candidate. The final runtime
JSON was truncated in logcat; CI status was failure despite the pass
marker. The replacement evidence transport validates the complete
report by SHA-256, without uploading APKs or changing approval flags.
The reduced size and upstream source/notice evidence are not a legal
or physical-device release approval.

### On-device access to bundled native notices (2026-12-21)

The owner specifically deferred the distribution model decision until
after testing. The compliance JSON remains pending and unchanged.
The existing software licenses screen now lazily includes the native
FFmpeg notice entries, using a read-only Android channel over the
assets already packaged by the candidate workflow (not a second copy).
The channel accepts no caller-supplied path, checks manifest format,
bounds total bytes and entry count, rejects duplicate/unsafe paths,
and verifies size and SHA-256 for every asset before providing text.
A missing or invalid bundle is reported honestly in the UI. This
does not imply the stable GPL build is distribution-ready.

The candidate QA requires the exact AAR identity, 72 files totaling
672,371 raw bytes, the OpenH264 notice, rejection of caller arguments
and registration of all 72 entries plus a provenance entry. The compact
visual QA also checks the actual Flutter license registry. These are
new runtime gates, not yet observed device results. No extra copy of
native notices was added to the APK. Final size will be measured again.

Evidence sources: FFmpeg's own recommended compliance checklist
(https://ffmpeg.org/legal.html) calls for exact corresponding source,
build instructions and a suitable linking/distribution arrangement.
Cisco distinguishes its separately distributed binary module and
source-built/redistributed OpenH264 in https://www.openh264.org/faq.html.
Do not infer patent coverage from BSD code licensing or bundled notices.
Source/relinking, codec/distribution, security and physical device gates
remain unresolved; no legal clearance or publication authorization.
