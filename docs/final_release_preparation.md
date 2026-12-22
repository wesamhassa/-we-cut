# WE CUT 3.0.0 — release preparation (2026-12-22)

## Decision and scope

The owner selected distribution of an APK to other people **subject to license
compliance**. This does not by itself approve publishing the source code or
establish patent clearance. This branch freezes application code at
7c13fbd57bf4731368af4384fc76df98862f28e9 (tree 3c50d87c38e512f6d488044bbfccdce0600f2974).
No merge to main, no APK upload, no release tag. Keep all three supported Android
ABI splits; use compact packaging to reduce download size without removing
features or the WE CUT watermark. The candidate is not a production-signed
or license-approved release.

## Existing evidence

* Physical Infinix X6728, Android SDK 35, arm64-v8a: validated local report
  WE-CUT-USB-libopenh264-20261222-041843.json, PASS, verified 300-second 4K
  software/automatic paths, 9000 video frames, 300 audio comparison windows,
  unchanged source, watermark samples and active 4K cancellation.
* 4K manual 1060743 ms; automatic 1055819 ms; output 905919788 bytes each;
  reported SSIM 0.9976678197777801, minimum 0.995604.
  Separate independent codec diagnostic found that the available MediaTek
  AVC/HEVC encoders did not advertise 3840x2160 at the requested rate: the
  software fallback is necessary on this phone. Do not promise faster 4K on it.
* The same tested source passed candidate CI (50939499314), runtime smoke
  (50939499143), speech server (50939499640), Android build (50939499606).
  The compact candidate ARM64 APK previously measured 38,340,179 bytes vs
  81,114,255 bytes with standard packaging. This is **download** size, not
  installed size; a new build/signature can change the exact file size.
* Existing published Android build 202 (android-build-202-1): ARM64 APK
  66,115,157 bytes; prior release workflow used a persistent signing key.
  Build 203 is proposed for the new candidate; verify previous actual
  manifest versionCode and signing certificate, then use a larger build
  number for the final release if a newer version has been published.
  The code's versionName remains 3.0.0; package identity com.wecut.we_cut.

## Candidate build and final gates

The read-only CI workflow on this branch migrates the wrapper only in its
isolated checkout to ffmpeg_kit_flutter_new_full 3.0.0, resolves the lock
from the tested base, enforces the resulting lock and prints it for pinning
before final build. It builds the compact candidate with
WE_CUT_LGPL_CANDIDATE=true, not the old GPL production variant. It checks
alignment, ABI payload, target identity, manifest, font and engine notices,
the exact com.antonkarpenko:ffmpeg-kit-full:2.3.0 AAR, and records a full
dependency/native inventory without publishing any APK. It checks whether
the previously configured owner-controlled signing certificate matches the
last published APK, without exposing key material.

Required before distribution (not asserted by automated tests):

- Freeze the actual candidate lockfile from CI, review any delta from the
  tested dependencies, and reproduce all splits from the same reviewed lock.
- Qualified reviewer to match exact native binary/source revisions, patches,
  configure flags, library build and corresponding-source/relinking terms;
  collect corresponding source and required notices with the distribution.
  Review third-party patent/codec obligations including OpenH264; its BSD
  source licensing is distinct from Cisco's patent coverage for its own
  distributed binary. Do not assume the AAR is covered by that arrangement.
  Review remaining package licenses, security advisories, font/model rights
  and content rights; record review evidence and exact inventory hash in
  docs/release_compliance.json. Keep that file pending until review is complete.
- Only after the above and final approval: reproduce candidate build,
  sign with the owner-controlled persistent key, verify the certificate
  against the existing installed/published release and check the new APK
  versionCode exceeds the old one. Validate update and project preservation
  on a backed-up device; don't uninstall or change package identity to bypass
  signature mismatch. Verify the final signed package before publication.
- Do not use the older stable GPL Android workflow for the candidate final
  release. Prepare a separate gated final candidate job with locked
  dependencies, strict license/inventory gate and persistent signing.
  All APKs in this evidence run are transient runner files.
- Final distribution remains BLOCKED while the review and final signing
  checks are pending. No release approval is inferred from the USB PASS.

Official references:
- https://ffmpeg.org/legal.html
- https://www.openh264.org/faq.html
- https://developer.android.com/studio/publish/app-signing
- https://pub.dev/packages/ffmpeg_kit_flutter_new_full/versions/3.0.0

## Follow-up on build 50955710782

All three compact APKs compiled: ARM64 38,340,179 bytes, ARMv7
50,142,957 bytes, x86_64 34,633,357 bytes. The first identity check failed
because Flutter 3.50.3 offsets versionCode by ABI. Correct expected codes
for base 203: ARMv7 1203, ARM64 2203, x86_64 4203 (Flutter's ABI_VERSION
map is 1, 2 and 4 respectively). This is a validation-script fix only.
The exact candidate lock from the successful dependency-resolution step has
SHA-256 83614a06af970f17e10567cf191623bce8b55d7ebe5557ce835676e2045f6db7.
Its 146 package entries differ from the base lock only in replacing the
FFmpeg wrapper with the Full 3.0.0 variant; every common dependency entry
is identical. The lock is now tracked at release/candidate-pubspec.lock and
enforced before any subsequent build. No app source, codec settings or
quality changed. The follow-up job checks signing-certificate and prior
version compatibility before spending build time. License approval still
pending; no final APK or merge.

## Follow-up on candidate evidence run 50957714704

All technical evidence steps completed successfully. The three unchanged compact
APK sizes were 38,340,179; 50,142,957; and 34,633,357 bytes for ARM64, ARMv7,
and x86_64. The strict ABI, identity (ARM64 2203 versus published 2202),
privacy manifest, 64-bit 16 KiB alignment, packaged notices and native
payload checks succeeded. AAR native identity matches were 9, 17, 9 for
ARM64, ARMv7, x86_64. Candidate inventory: 146 Dart packages, 51 native
libraries; exact digest
fc12dd6b4bf429f5e12ba8ce286e2718231944e0670247b88bc4ef14b9f6f376.
The job reported signing as pending due to its legacy output parser expecting
"Signer #1" while apksigner 37 emitted "V2 Signer:". An empty parsed value was
unreliable and is not proof of a key mismatch. The corrected parser rejects
absent or ambiguous fingerprints. The verification branch independently
compares the persistent public certificate to the hash-pinned existing APK
and rehearses signing on a disposable copy, never publishing it. It also
checks the five remaining source origins from the exact AAR notice. These
are technical evidence checks, not correspondence/relinking or commercial
patent clearance. The release compliance status remains pending.
