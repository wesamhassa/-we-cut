"""Test SDK prerequisite retries without downloading or booting an emulator."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/prepare_android_emulator.sh"


class EmulatorPreflightTests(unittest.TestCase):
    def run_case(self, mode, status, attempts):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sdk = root / "cmdline-tools/latest/bin/sdkmanager"
            sdk.parent.mkdir(parents=True)
            sdk.write_text('''#!/usr/bin/env bash
set -euo pipefail
test "$1" = "--sdk_root=$ANDROID_HOME"
test "$2" = "--install"
test "$3" = "emulator"
test "$4" = "platform-tools"
test "$5" = "system-images;android-35;google_apis;x86_64"
test "$6" = "--channel=0"
count="$(cat "$ANDROID_HOME/attempts" 2>/dev/null || echo 0)"
count=$((count+1))
echo "$count" > "$ANDROID_HOME/attempts"
if [[ "$FAKE_MODE" == "always_fail" ]] || [[ "$FAKE_MODE" == "retry" && "$count" == 1 ]]; then exit 1; fi
image="$ANDROID_HOME/system-images/android-35/google_apis/x86_64"
mkdir -p "$ANDROID_HOME/emulator" "$ANDROID_HOME/platform-tools" "$image"
touch "$ANDROID_HOME/emulator/emulator" "$ANDROID_HOME/platform-tools/adb"
chmod +x "$ANDROID_HOME/emulator/emulator" "$ANDROID_HOME/platform-tools/adb"
echo "Pkg.Revision = 1" > "$image/source.properties"
if [[ "$FAKE_MODE" != "incomplete" ]]; then echo test-image > "$image/system.img"; fi
''')
            sdk.chmod(0o755)
            env=dict(os.environ, ANDROID_HOME=str(root), FAKE_MODE=mode,
                     WE_CUT_EMULATOR_RETRY_DELAY_SECONDS="0", WE_CUT_EMULATOR_TIMEOUT_SECONDS="5")
            result=subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, status, result.stdout+result.stderr)
            self.assertEqual(int((root/"attempts").read_text()), attempts)

    def test_first_success(self): self.run_case("success", 0, 1)
    def test_retry_then_success(self): self.run_case("retry", 0, 2)
    def test_three_failures(self): self.run_case("always_fail", 1, 3)
    def test_incomplete_files(self): self.run_case("incomplete", 1, 3)


if __name__ == "__main__":
    unittest.main()
