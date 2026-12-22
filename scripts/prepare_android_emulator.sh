#!/usr/bin/env bash
# CI prerequisite only: retry incomplete SDK downloads before launching QA.
set -euo pipefail
root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[[ -n "$root" && -d "$root" ]] || { echo "Android SDK directory unavailable" >&2; exit 2; }
root="$(cd "$root" && pwd -P)"
sdkmanager="$root/cmdline-tools/latest/bin/sdkmanager"
image="$root/system-images/android-35/google_apis/x86_64"
delay="${WE_CUT_EMULATOR_RETRY_DELAY_SECONDS:-5}"
limit="${WE_CUT_EMULATOR_TIMEOUT_SECONDS:-300}"
[[ "$delay" =~ ^(0|[1-9][0-9]*)$ && "$limit" =~ ^[1-9][0-9]*$ ]] || exit 2
[[ -x "$sdkmanager" ]] || { echo "Android sdkmanager unavailable" >&2; exit 2; }
valid_sdk() {
  [[ -x "$root/emulator/emulator" && -x "$root/platform-tools/adb" &&
     -s "$image/system.img" && -s "$image/source.properties" ]]
}
for attempt in 1 2 3; do
  echo "WE_CUT_EMULATOR_INSTALL_ATTEMPT $attempt"
  if timeout "$limit" "$sdkmanager" --sdk_root="$root" --install emulator platform-tools "system-images;android-35;google_apis;x86_64" --channel=0 </dev/null; then
    if valid_sdk; then echo "WE_CUT_EMULATOR_READY"; exit 0; fi
    echo "SDK installation returned success without verified emulator/image files" >&2
  fi
  if (( attempt < 3 )); then sleep "$((delay*attempt))"; fi
done
echo "Emulator SDK could not be verified after 3 attempts" >&2
exit 1
