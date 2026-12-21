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
    report="$(grep WE_CUT_CANDIDATE_REPORT <<<"$log" | tail -n 1 | sed 's/^.*WE_CUT_CANDIDATE_REPORT //')"
    printf '%s\n' "$report"
    QA_REPORT="$report" python3 - <<'PY'
import json,os
r=json.loads(os.environ["QA_REPORT"])
assert len(r["exports"])==2 and len(r["formats"])==8 and len(r["benchmarks"])==2
assert all(r[key] for key in ("effect","transition","proxy","layers","smart","timeline","watermark","lossless_mask","person_composite","source_unchanged"))
PY
    echo "Candidate Android runtime passed; no APK or artifact uploaded."
    exit 0
  fi
  sleep 2
done
adb logcat -d -s flutter:I AndroidRuntime:E || true
echo "Candidate runtime timed out" >&2
exit 1
