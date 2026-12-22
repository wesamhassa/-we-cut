undefined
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
