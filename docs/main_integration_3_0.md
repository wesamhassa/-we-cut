# WE CUT 3.0.0 integration — 2026-12-22
Owner explicitly requested merge and personal-only installation on the Infinix X6728.
The public commercial release is still blocked: license review, Play account, and Play
requirements remain pending. No public APK or AAB is authorized by this merge.

Integration combines main 274ebe6803a9eb665b68bb24e8b6b26886801605 and
release preparation 5ccd7787e50e7c04aa60347fa5a1a145b5c3199f with both parents.
The development-side versions of the 12 overlapping files retain the reviewed parity
implementations (account, guest mode, media intake, audio presets/effects, design/audio
studio, direct links, video export and branding); the sole main-only changed path,
speech-server pull-request workflow, retains main's version. The tested compact release
evidence workflow now runs from main instead of the legacy GPL push-build workflow.
The legacy workflow may not publish from main/release branches.

The Play-only update and URL restrictions are compile-time gated; a direct personal APK
uses the original sideload settings. Preserve original signing identity. The physically
tested compact candidate remains the media baseline, not a commercial release approval.
The actual merged candidate and personal signed APK require verification.
