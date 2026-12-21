#!/usr/bin/env bash
set -euo pipefail
apk=build/app/outputs/flutter-apk/app-x86_64-debug.apk
app=com.wecut.we_cut
remote_report=app_flutter/wecut_candidate_qa_report.json
validator="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/validate_android_candidate_report.py"
stage_timeout=${WE_CUT_QA_STAGE_TIMEOUT_SECONDS:-120}
suite_timeout=${WE_CUT_QA_SUITE_TIMEOUT_SECONDS:-720}
for value in "$stage_timeout" "$suite_timeout"; do
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid QA timeout" >&2; exit 2; }
done
test -s "$apk"
adb wait-for-device
# These CI scripts change connectivity and replace an app. Never target a phone.
if [[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" != 1 &&
      "$(adb shell getprop ro.boot.qemu | tr -d '\r')" != 1 ]]; then
  echo "Emulator required; use the isolated phone runner for a physical device" >&2
  exit 2
fi
adb shell svc wifi disable
adb shell svc data disable
adb install -r "$apk"
# This process belongs exclusively to the isolated emulator test. Stop any
# unfinished native command in that process, never other editing sessions.
report_file="$(mktemp)"
trap 'timeout 15s adb shell am force-stop "$app" >/dev/null 2>&1 || true; rm -f "$report_file"' EXIT
adb shell am force-stop "$app"
timeout 15s adb shell run-as "$app" rm -f "$remote_report" "$remote_report.tmp"
adb logcat -c
timeout 60s adb shell am start -W -n "$app/.MainActivity"
started=$SECONDS
last_progress=$SECONDS
last_stage="startup (no Flutter stage received)"
while (( SECONDS-started < suite_timeout )); do
  log="$(timeout 10s adb logcat -d -s flutter:I AndroidRuntime:E 2>/dev/null || true)"
  next_stage="$(grep 'WE_CUT_CANDIDATE_STAGE ' <<<"$log" | tail -n 1 | sed 's/^.*WE_CUT_CANDIDATE_STAGE //' || true)"
  if [[ -n "$next_stage" && "$next_stage" != "$last_stage" ]]; then
    last_stage="$next_stage"
    last_progress=$SECONDS
    printf 'Candidate stage: %s\n' "$last_stage"
  fi
  if grep -q WE_CUT_CANDIDATE_FAIL <<<"$log"; then printf '%s\n' "$log"; exit 1; fi
  if grep -q WE_CUT_CANDIDATE_PASS <<<"$log"; then
    marker="$(grep 'WE_CUT_CANDIDATE_PASS ' <<<"$log" | tail -n 1 | sed 's/^.*WE_CUT_CANDIDATE_PASS //' || true)"
    if [[ ! "$marker" =~ ^[0-9a-f]{64}$ ]]; then
      echo "Invalid candidate report marker" >&2; exit 1
    fi
    grep 'WE_CUT_CANDIDATE_STAGE' <<<"$log" || true
    if ! timeout 15s adb exec-out run-as "$app" cat "$remote_report" > "$report_file"; then
      echo "Could not retrieve complete candidate report" >&2; exit 1
    fi
    python3 "$validator" "$report_file" "$marker"
    echo "Candidate Android runtime passed; no APK or artifact uploaded."
    exit 0
  fi
  if (( SECONDS-last_progress >= stage_timeout )); then
    printf '%s\n' "$log"
    echo "Candidate stage timed out: $last_stage" >&2
    exit 1
  fi
  sleep 2
done
timeout 10s adb logcat -d -s flutter:I AndroidRuntime:E || true
echo "Candidate total runtime timed out; last stage: $last_stage" >&2
exit 1
