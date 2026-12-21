#!/usr/bin/env bash
set -euo pipefail
apk=build/app/outputs/flutter-apk/app-x86_64-debug.apk
test -s "$apk"
adb wait-for-device
adb shell settings put system screen_off_timeout 600000
adb shell wm size 1080x1920
adb shell wm density 420
# Exercise app startup and font rendering without a network connection.
adb shell svc wifi disable
adb shell svc data disable
start_ms=$(date +%s%3N)
adb install -r "$apk"
echo "WE_CUT_INSTALL_MS $(( $(date +%s%3N) - start_ms ))"
code_path="$(adb shell pm path com.wecut.we_cut | tr -d '\r' | sed -n 's/^package:\(.*\)\/base.apk$/\1/p' | head -1)"
# This is code-directory disk use only, not total installed data or physical phone measurement.
if [[ -n "$code_path" ]]; then
  echo "WE_CUT_CODE_DIRECTORY_KIB"
  adb shell run-as com.wecut.we_cut du -sk "$code_path" || true
fi
adb logcat -c
adb shell am start -W -n com.wecut.we_cut/.MainActivity
mkdir -p qa-evidence
wait_for() {
  local marker="$1" loops="$2" log
  for ((i=0;i<loops;i++)); do
    log="$(adb logcat -d -s flutter:I 2>/dev/null || true)"
    if grep -q WE_CUT_QA_FAIL <<<"$log"; then printf '%s\n' "$log"; exit 1; fi
    if grep -q "$marker" <<<"$log"; then return 0; fi
    sleep 2
  done
  adb logcat -d -s flutter:I AndroidRuntime:E || true
  echo "Timed out waiting for $marker" >&2
  exit 1
}
wait_for WE_CUT_QA_HOME_READY 60
adb exec-out screencap -p > qa-evidence/home.png
wait_for WE_CUT_QA_EXPORT_READY 90
adb exec-out screencap -p > qa-evidence/export.png
wait_for WE_CUT_QA_PASS 240
for name in report.json arabic-frame.png watermark-frame.png; do
  adb exec-out run-as com.wecut.we_cut cat "app_flutter/WE_CUT/qa/$name" > "qa-evidence/$name"
  test -s "qa-evidence/$name"
done
python3 - <<'PY'
import json
from pathlib import Path
report=json.loads(Path("qa-evidence/report.json").read_text())
assert report["status"]=="passed" and len(report["exports"])==4
assert report["arabic_text_aspect"]
assert len(report["benchmarks"])==2
assert len(report["hybrid_benchmarks"])==4
assert {(r["height"], r["auto"]) for r in report["hybrid_benchmarks"]} == {(720,False),(720,True),(1080,False),(1080,True)}
for row in report["hybrid_benchmarks"]:
    assert row["frames"]>=119 and row["ssim"]>=.90 and abs(row["samples"]-192000)<4800
    assert row["hardware_attempted"]==row["auto"]
    assert row["engine"] in ("ffmpeg","media3")
    if not row["auto"]: assert row["engine"]=="ffmpeg"
for row in report["benchmarks"]:
    assert row["frames"]>=119 and row["ssim"]>=.85
for row in report["exports"]:
    assert len(row["watermark_ink"])==3 and min(row["watermark_ink"])>10
for p in Path("qa-evidence").glob("*.png"):
    assert p.read_bytes()[:8]==b"\x89PNG\r\n\x1a\n",p
assert len(list(Path("qa-evidence").glob("*.png")))==4
print(json.dumps(report,indent=2))
PY
echo "QA checked the local emulator only; no APK upload."
