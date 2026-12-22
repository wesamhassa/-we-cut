#!/usr/bin/env bash
set -euo pipefail
apk="${WE_CUT_QA_APK:-build/app/outputs/flutter-apk/app-x86_64-debug.apk}"
expected_encoder="${WE_CUT_QA_ENCODER:-libx264}"
expected_packaging="${WE_CUT_QA_PACKAGING:-standard}"
case "$expected_encoder" in libx264|libopenh264) ;; *) echo "Unknown expected encoder" >&2; exit 2;; esac
test -s "$apk"
case "$expected_packaging" in standard|compact) ;; *) echo "Unknown expected packaging" >&2; exit 2;; esac
python3 scripts/package_size_experiment.py "$apk" --abi x86_64 --verify-mode "$expected_packaging"
adb wait-for-device
# These CI scripts change connectivity and replace an app. Never target a phone.
if [[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" != 1 &&
      "$(adb shell getprop ro.boot.qemu | tr -d '\r')" != 1 ]]; then
  echo "Emulator required; use the isolated phone runner for a physical device" >&2
  exit 2
fi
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
adb shell am force-stop com.wecut.we_cut
# CI-only host fixtures go directly into the debuggable app's private directory,
# not into its APK or repository. Check their byte identity after transfer.
fixtures="${WE_CUT_QA_FIXTURES:-${RUNNER_TEMP:?RUNNER_TEMP required}/wecut-highres-fixtures}"
qa_input="app_flutter/WE_CUT/qa-input"
cleanup_fixture() {
  adb shell run-as com.wecut.we_cut rm -rf "$qa_input" >/dev/null 2>&1 || true
}
trap cleanup_fixture EXIT
bash scripts/push_android_qa_fixtures.sh "$fixtures"
# Do not accidentally reuse evidence from a separately installed QA entrypoint.
adb shell run-as com.wecut.we_cut rm -f app_flutter/WE_CUT/qa/report.json app_flutter/WE_CUT/qa/arabic-frame.png app_flutter/WE_CUT/qa/watermark-frame.png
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
wait_for WE_CUT_QA_PASS 900
for name in report.json arabic-frame.png watermark-frame.png; do
  adb exec-out run-as com.wecut.we_cut cat "app_flutter/WE_CUT/qa/$name" > "qa-evidence/$name"
  test -s "qa-evidence/$name"
done
WE_CUT_QA_ENCODER="$expected_encoder" WE_CUT_QA_PACKAGING="$expected_packaging" python3 - <<'PY'
import json,os,re,subprocess
from pathlib import Path
report=json.loads(Path("qa-evidence/report.json").read_text())
assert report["status"]=="passed" and len(report["exports"])==4
assert report["encoder"]==os.environ["WE_CUT_QA_ENCODER"]
assert report["native_notice_registry"] is True
assert report["native_notice_count"]==(72 if os.environ["WE_CUT_QA_ENCODER"]=="libopenh264" else 0)
assert all(report[k] is True for k in ("arabic_text_aspect","arabic_text_overlay","clean_output","pre_cancellation","source_unchanged"))
assert len(report["benchmarks"])==2
assert len(report["hybrid_benchmarks"])==4
assert {(r["height"], r["auto"]) for r in report["hybrid_benchmarks"]} == {(720,False),(720,True),(1080,False),(1080,True)}
for row in report["hybrid_benchmarks"]:
    assert row["frames"]>=119 and row["ssim"]>=.90 and abs(row["samples"]-192000)<4800
    assert row["hardware_attempted"]==row["auto"]
    assert row["engine"] in ("ffmpeg","media3")
    if not row["auto"]: assert row["engine"]=="ffmpeg"
for row in report["benchmarks"]:
    assert row["codec"]==os.environ["WE_CUT_QA_ENCODER"] and 119<=row["frames"]<=121 and row["ssim"]>=.85
for row in report["exports"]:
    assert len(row["watermark_ink"])==3 and min(row["watermark_ink"])>10
for p in Path("qa-evidence").glob("*.png"):
    assert p.read_bytes()[:8]==b"\x89PNG\r\n\x1a\n",p
assert len(list(Path("qa-evidence").glob("*.png")))==4
commit=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip()
assert re.fullmatch(r'[0-9a-f]{40}',commit) and commit==os.environ.get('GITHUB_SHA',commit)
report['build_commit']=commit
report['packaging']=os.environ['WE_CUT_QA_PACKAGING']
Path('qa-evidence/report.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report,indent=2))
PY
python3 scripts/validate_high_resolution_report.py qa-evidence/report.json "$fixtures/manifest.json"
echo "QA checked the local emulator only; no APK upload."
