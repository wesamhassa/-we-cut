#!/usr/bin/env bash
set -euo pipefail
apk=build/app/outputs/flutter-apk/app-x86_64-debug.apk
app=com.wecut.we_cut
stage_timeout=${WE_CUT_QA_STAGE_TIMEOUT_SECONDS:-120}
suite_timeout=${WE_CUT_QA_SUITE_TIMEOUT_SECONDS:-720}
for value in "$stage_timeout" "$suite_timeout"; do
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid QA timeout" >&2; exit 2; }
done
test -s "$apk"
adb wait-for-device
adb shell svc wifi disable
adb shell svc data disable
adb install -r "$apk"
# This process belongs exclusively to the isolated emulator test. Stop any
# unfinished native command in that process, never other editing sessions.
trap 'timeout 15s adb shell am force-stop "$app" >/dev/null 2>&1 || true' EXIT
adb shell am force-stop "$app"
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
    report="$(grep WE_CUT_CANDIDATE_REPORT <<<"$log" | tail -n 1 | sed 's/^.*WE_CUT_CANDIDATE_REPORT //')"
    grep 'WE_CUT_CANDIDATE_STAGE' <<<"$log" || true
    printf '%s\n' "$report"
    QA_REPORT="$report" python3 - <<'PY'
import json,os,re
r=json.loads(os.environ["QA_REPORT"])
assert re.match(r"^n?8\.1\.3(?:$|[-+ ])",r["native_ffmpeg_version"])
assert len(r["exports"])==2 and len(r["formats"])==8 and len(r["benchmarks"])==2
assert r["implicit_quality"]["target_kbps"]==667 and r["implicit_quality"]["ssim"]>=.90
assert set(r["effect_cases"])=={"cinematic","warm","cool","monochrome","vintage","saturate","light","contrast","sharp","blur","vignette","grain"}
assert set(r["transition_cases"])=={"cut","fade","black","white","wipeLeft","wipeRight","slideLeft","slideRight","circle","dissolve"}
assert r["platform_blur"] and r["timed_lut"]
assert 0 <= r["denoise_quality"]["denoised_mse"] < .9*r["denoise_quality"]["noisy_mse"]
assert set(r["smart_cases"])=={"balance","denoise_silent","denoise_audio","sharpen","combined","stabilize_deflicker","chroma"}
assert all(r[key] for key in ("effect","transition","proxy","layers","smart","timeline","watermark","lossless_mask","person_composite","source_unchanged"))
PY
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
