# Independent physical-device AVC/HEVC probe

Baseline: development commit 7c13fbd57bf4731368af4384fc76df98862f28e9 passed all
CI checks and a 300-second physical Infinix X6728 4K QA run. Its 4K automatic
path attempted Media3 but ultimately used FFmpeg. 1080p automatic used Media3.
The existing native channel does not report a specific fallback reason; do
not infer a hardware limitation from the fallback alone.

This branch adds a disposable, local ARM64 Android API 29+ diagnostic only;
it cannot modify the baseline editor or its projects. It enumerates the regular
hardware AVC/HEVC encoders, tests 1080p/8 Mbps and 4K/24, 16, 12 Mbps at 30 fps,
and attempts 12 synthetic frames with an EGL surface only where the declared
size/rate/bitrate and surface support allow it. This is not a Media3 rendering
or long-video quality benchmark. Unsupported/lower-bitrate/HEVC results are
diagnostic evidence, not consent to alter quality, codec or format in WE CUT.
If hardware AVC 4K/24 Mbps is supported and actually encodes, use a separate
short instrumented Media3 test to isolate metadata, encoder and validation
fallback. If unavailable, retain the verified software path; evaluate other
options only with explicit quality/compliance tests.

Run from the source root with the Android SDK and JDK present:
`py -3.12 -X utf8 scripts/phone_codec_probe.py`.
The package is generated with a unique name and temporary signing key, grants no
permissions, has no networking, builds from source, collects only codec capability
results, and uninstalls only the temporary package it installed. No APK upload.
