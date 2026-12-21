#!/usr/bin/env bash
set -euo pipefail
apk=build/app/outputs/flutter-apk/app-x86_64-debug.apk
test -s "$apk"
adb wait-for-device
adb shell svc wifi disable
adb shell svc data disable
adb install -r "$apk"
adb logcat -c
adb shell am start -W -n com.wecut.we_cut/.MainActivity
for ((i=0;i<240;i++)); do
  log="$(adb logcat -d -s flutter:I 2>/dev/null || true)"
  if grep -q WE_CUT_CANDIDATE_FAIL <<<"$log"; then printf '%s\n' "$log"; exit 1; fi
  if grep -q WE_CUT_CANDIDATE_PASS <<<"$log"; then
    grep WE_CUT_CANDIDATE_REPORT <<<"$log"
    echo "Candidate Android runtime passed; no APK or artifact uploaded."
    exit 0
  fi
  sleep 2
done
adb logcat -d -s flutter:I AndroidRuntime:E || true
echo "Candidate runtime timed out" >&2
exit 1
