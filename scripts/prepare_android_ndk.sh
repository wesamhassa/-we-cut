#!/usr/bin/env bash
# CI-only prerequisite. Never changes an application's Gradle configuration.
set -euo pipefail
revision=28.2.13676358
root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[[ -n "$root" && -d "$root" ]] || { echo "Android SDK directory unavailable" >&2; exit 2; }
root="$(cd "$root" && pwd -P)"
ndk="$root/ndk/$revision"
sdkmanager="$root/cmdline-tools/latest/bin/sdkmanager"
delay="${WE_CUT_NDK_RETRY_DELAY_SECONDS:-5}"
limit="${WE_CUT_NDK_TIMEOUT_SECONDS:-420}"
[[ "$delay" =~ ^(0|[1-9][0-9]*)$ && "$limit" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid retry configuration" >&2; exit 2; }

valid_ndk() {
  [[ -f "$ndk/source.properties" && -x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" ]] &&
    grep -Eq '^Pkg\.Revision[[:space:]]*=[[:space:]]*28\.2\.13676358[[:space:]]*$' "$ndk/source.properties"
}

if valid_ndk; then echo "WE_CUT_NDK_READY $revision already installed"; exit 0; fi
[[ -x "$sdkmanager" ]] || { echo "Android sdkmanager unavailable" >&2; exit 2; }
for attempt in 1 2 3; do
  echo "WE_CUT_NDK_INSTALL_ATTEMPT $attempt revision=$revision"
  # Retry only the prerequisite install, not arbitrary application build
  # failures. Leave all other SDK/NDK revisions untouched.
  if timeout "$limit" "$sdkmanager" --sdk_root="$root" --install "ndk;$revision" </dev/null; then
    if valid_ndk; then echo "WE_CUT_NDK_READY $revision installed"; exit 0; fi
    echo "NDK installation returned success without verified files" >&2
  fi
  if (( attempt < 3 )); then sleep "$((delay*attempt))"; fi
done
echo "NDK $revision could not be verified after 3 attempts" >&2
exit 1
