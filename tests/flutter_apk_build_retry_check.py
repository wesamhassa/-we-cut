"""Deterministic CI retry policy tests; no Flutter, Android SDK, or network."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT=Path(__file__).resolve().parents[1]/"scripts/run_flutter_apk_build.sh"
FAKE=r'''#!/usr/bin/env bash
set -euo pipefail
test "$1" = "build"
test "$2" = "apk"
test "$3" = "--debug"
test "$4" = "--target"
test "$5" = "a path/test.dart"
n="$(cat "$COUNTER" 2>/dev/null || echo 0)"
n=$((n+1))
echo "$n" > "$COUNTER"
if [[ "$MODE" == "ok" || ("$MODE" == "retry" && "$n" == 2) ]]; then exit 0;fi
case "$MODE" in
 retry|rate) echo "Could not GET 'https://repo.maven.apache.org/maven2/kotlin.pom'. Received status code 429 from server: Too Many Requests"; exit 7;;
 code) echo "lib/main.dart:12:7: Error: Expected an identifier"; exit 8;;
 mixed) echo "Could not GET 'https://repo.maven.apache.org/maven2/kotlin.pom'. Received status code 429 from server: Too Many Requests"; echo "lib/main.dart:12:7: Error: Expected an identifier"; exit 9;;
 missing) echo "Could not resolve org.foo:missing. Received status code 404 from server: Not Found"; exit 10;;
 irrelevant) echo "Unexpected application error: 429"; exit 11;;
 eof) if [[ "$n" == 2 ]]; then exit 0; fi; echo "Could not download org.foo:bar: Premature EOF"; exit 12;;
 interrupt) echo "Could not GET artifact; Received status code 429 from server"; exit 130;;
esac
'''


class RetryCheck(unittest.TestCase):
    def run_case(self,mode,code,attempts):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            flutter=root/"flutter"
            flutter.write_text(FAKE)
            flutter.chmod(0o755)
            count=root/"counter"
            env=dict(os.environ,PATH=f"{root}:{os.environ['PATH']}",MODE=mode,COUNTER=str(count),
                     WE_CUT_GRADLE_RETRY_DELAY_SECONDS="0")
            result=subprocess.run(["bash",str(SCRIPT),"--debug","--target","a path/test.dart"],
                env=env,capture_output=True,text=True,timeout=10)
            self.assertEqual(result.returncode,code,result.stdout+result.stderr)
            self.assertEqual(int(count.read_text()),attempts)
            self.assertEqual(result.stdout.count("WE_CUT_GRADLE_BUILD_ATTEMPT"),attempts)
            self.assertEqual(result.stderr.count("WE_CUT_GRADLE_REPOSITORY_RETRY"),attempts-1)
    def test_ok(self): self.run_case("ok",0,1)
    def test_rate_limit_then_ok(self): self.run_case("retry",0,2)
    def test_rate_limit_persistent(self): self.run_case("rate",7,3)
    def test_compiler_error(self): self.run_case("code",8,1)
    def test_rate_limit_and_compiler_error(self): self.run_case("mixed",9,1)
    def test_not_found(self): self.run_case("missing",10,1)
    def test_unrelated_number(self): self.run_case("irrelevant",11,1)
    def test_eof_then_ok(self): self.run_case("eof",0,2)
    def test_cancelled(self): self.run_case("interrupt",130,1)


if __name__=="__main__":
    unittest.main()
