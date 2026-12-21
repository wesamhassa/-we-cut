#!/usr/bin/env bash
set -euo pipefail
fixtures="${1:?Provide fixture manifest directory}"
test -s "$fixtures/manifest.json"
if [[ "$(adb shell getprop ro.kernel.qemu | tr -d '\r')" != 1 &&
      "$(adb shell getprop ro.boot.qemu | tr -d '\r')" != 1 ]]; then
  echo "Emulator required; use the isolated phone runner for a physical device" >&2
  exit 2
fi
qa_input="app_flutter/WE_CUT/qa-input"
adb shell run-as com.wecut.we_cut rm -rf "$qa_input"
adb shell run-as com.wecut.we_cut mkdir -p "$qa_input"
for height in 1080 2160; do
  name="source_$height.mp4"
  expected="$(python3 - "$fixtures/manifest.json" "$height" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))
assert data["recipe"]==3
print(next(f["sha256"] for f in data["fixtures"] if f["height"]==int(sys.argv[2])))
PY
)"
  test "$(sha256sum "$fixtures/$name" | cut -d' ' -f1)" = "$expected"
  adb shell -T "run-as com.wecut.we_cut sh -c 'cat > $qa_input/$name'" < "$fixtures/$name"
  actual="$(adb exec-out run-as com.wecut.we_cut cat "$qa_input/$name" | sha256sum | cut -d' ' -f1)"
  test "$actual" = "$expected"
  echo "WE_CUT_QA_FIXTURE $height $actual"
done
