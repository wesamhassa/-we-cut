"""Exercise the isolated emulator watchdog with a deterministic fake adb."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

RUNNER = Path(__file__).resolve().parents[1] / "scripts/run_android_candidate_qa.sh"
KEYS = ("effect", "transition", "proxy", "layers", "smart", "timeline",
        "watermark", "lossless_mask", "person_composite", "source_unchanged")
REPORT = json.dumps(dict(native_ffmpeg_version='n8.1.3',exports=[{}, {}], formats=[{}] * 8, benchmarks=[{}, {}],
                         implicit_quality=dict(target_kbps=667,ssim=.95),
                         effect_cases=['cinematic','warm','cool','monochrome','vintage','saturate','light','contrast','sharp','blur','vignette','grain'],
                         transition_cases=['cut','fade','black','white','wipeLeft','wipeRight','slideLeft','slideRight','circle','dissolve'],
                         platform_blur=True,timed_lut=True,denoise_quality=dict(noisy_mse=20,denoised_mse=4),
                         smart_cases=['balance','denoise_silent','denoise_audio','sharpen','combined','stabilize_deflicker','chroma'],
                         **dict.fromkeys(KEYS, True)))
STAGE = "WE_CUT_CANDIDATE_STAGE 13 native_transition.mp4"


def run_case(log, expected_status, expected_message, *, stage_timeout="1"):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        apk = root / "build/app/outputs/flutter-apk/app-x86_64-debug.apk"
        apk.parent.mkdir(parents=True)
        apk.write_bytes(b"fake apk")
        bin_dir = root / "bin"
        bin_dir.mkdir()
        adb = bin_dir / "adb"
        adb.write_text(
            '#!/usr/bin/env bash\n'
            'printf "%s\\n" "$*" >> "$FAKE_CALLS"\n'
            'if [[ "$1 $2" == "logcat -d" ]]; then printf "%s\\n" "$FAKE_LOG"; fi\n'
        )
        adb.chmod(0o755)
        calls = root / "calls"
        env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}",
                   FAKE_LOG=log, FAKE_CALLS=str(calls),
                   WE_CUT_QA_STAGE_TIMEOUT_SECONDS=stage_timeout,
                   WE_CUT_QA_SUITE_TIMEOUT_SECONDS="8")
        process = subprocess.run(["bash", str(RUNNER)], cwd=root, env=env,
                                 capture_output=True, text=True, timeout=15)
        output = process.stdout + process.stderr
        assert process.returncode == expected_status, output
        assert expected_message in output, output
        if stage_timeout != "0":
            # One force-stop before launch and one on exit, including failures.
            assert calls.read_text().count("shell am force-stop com.wecut.we_cut") == 2


if __name__ == "__main__":
    run_case(f"{STAGE}\nWE_CUT_CANDIDATE_REPORT {REPORT}\nWE_CUT_CANDIDATE_PASS",
             0, "Candidate Android runtime passed")
    run_case(f"{STAGE}\nWE_CUT_CANDIDATE_FAIL deliberate",
             1, "WE_CUT_CANDIDATE_FAIL deliberate")
    run_case(f"{STAGE}\nWE_CUT_CANDIDATE_REPORT {{}}\nWE_CUT_CANDIDATE_PASS",
             1, "KeyError")
    run_case(STAGE, 1, "Candidate stage timed out: 13 native_transition.mp4")
    run_case("", 1, "Candidate stage timed out: startup (no Flutter stage received)")
    run_case("", 2, "Invalid QA timeout", stage_timeout="0")
    print("Candidate watchdog: success, explicit failure, malformed report, stage timeout, startup timeout and invalid configuration passed")
