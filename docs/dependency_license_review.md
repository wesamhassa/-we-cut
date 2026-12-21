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
