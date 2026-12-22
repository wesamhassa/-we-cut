"""Test the retry/verification path without downloading any Android SDK."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/prepare_android_ndk.sh"
REV = "28.2.13676358"


class NdkPreflightTests(unittest.TestCase):
    def run_case(self, mode, expected_status, expected_attempts):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            sdk = root / "cmdline-tools/latest/bin/sdkmanager"
            sdk.parent.mkdir(parents=True)
            sdk.write_text('''#!/usr/bin/env bash
set -euo pipefail
test "$1" = "--sdk_root=$ANDROID_HOME"
test "$2" = "--install"
test "$3" = "ndk;28.2.13676358"
count="$(cat "$ANDROID_HOME/attempts" 2>/dev/null || echo 0)"
count=$((count+1))
echo "$count" > "$ANDROID_HOME/attempts"
if [[ "$FAKE_MODE" == "always_fail" ]] || [[ "$count" == 1 ]]; then exit 1; fi
if [[ "$FAKE_MODE" == "incomplete" ]]; then exit 0; fi
ndk="$ANDROID_HOME/ndk/28.2.13676358"
mkdir -p "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
echo "Pkg.Revision = 28.2.13676358" > "$ndk/source.properties"
touch "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
chmod +x "$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
''')
            sdk.chmod(0o755)
            if mode == "preinstalled":
                ndk=root/"ndk"/REV
                clang=ndk/"toolchains/llvm/prebuilt/linux-x86_64/bin/clang"
                clang.parent.mkdir(parents=True)
                clang.touch()
                clang.chmod(0o755)
                (ndk/"source.properties").write_text("Pkg.Revision = "+REV+"\n")
            env=dict(os.environ,ANDROID_HOME=str(root),FAKE_MODE=mode,
                     WE_CUT_NDK_RETRY_DELAY_SECONDS="0",WE_CUT_NDK_TIMEOUT_SECONDS="5")
            result=subprocess.run(["bash",str(SCRIPT)],env=env,capture_output=True,text=True,timeout=20)
            self.assertEqual(result.returncode,expected_status,result.stdout+result.stderr)
            count=root/"attempts"
            self.assertEqual(int(count.read_text()) if count.exists() else 0,expected_attempts)

    def test_installed(self):self.run_case("preinstalled",0,0)
    def test_retry_then_success(self):self.run_case("retry",0,2)
    def test_three_failures(self):self.run_case("always_fail",1,3)
    def test_success_without_files_is_rejected(self):self.run_case("incomplete",1,3)


if __name__=="__main__":
    unittest.main()
