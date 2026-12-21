"""Exercise the isolated emulator watchdog / lossless report transfer with fake adb."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

RUNNER = Path(__file__).resolve().parents[1] / "scripts/run_android_candidate_qa.sh"
KEYS = ("effect", "transition", "proxy", "layers", "smart", "timeline",
        "watermark", "lossless_mask", "person_composite", "source_unchanged",
        "platform_blur","timed_lut","filter_inventory_verified","native_notice_registry")
REPORT_DATA = dict(schema=1,status="passed",native_ffmpeg_version="n8.1.3",filter_count=200,
    native_notice_count=72,native_notice_bytes=672371,native_notice_aar_sha256="ddd0a2db9d5611bd28dd1a872f6bb54d501355f2e2416f1d7e2ccce21fa15354",
    exports=[dict(kbps=k,ssim=.98,frames=60,samples=96256,bytes=204800,elapsed_ms=1000) for k in (1000,2500)],
    formats=[dict(format=f,bytes=2000,elapsed_ms=200) for f in ("mov","mkv","avi","webm","mp3","m4a","wav","flac")],
    benchmarks=[dict(codec="libopenh264",repeat=i,width=1280,height=720,video_kbps=5000,
                     frames=120,ssim=.99,bytes=2400000,elapsed_ms=2000,duration_ms=4000,real_time_factor=.5) for i in (1,2)],
    implicit_quality=dict(target_kbps=667,ssim=.95,frames=60,bytes=200000,elapsed_ms=1000),
    effect_cases=["cinematic","warm","cool","monochrome","vintage","saturate","light","contrast","sharp","blur","vignette","grain"],
    transition_cases=["cut","fade","black","white","wipeLeft","wipeRight","slideLeft","slideRight","circle","dissolve"],
    denoise_quality=dict(noisy_mse=20,denoised_mse=4),
    smart_cases=["balance","denoise_silent","denoise_audio","sharpen","combined","stabilize_deflicker","chroma"],
    # Deliberately exceed Android's log line length, including UTF-8.
    long_fixture="اختبار"*1000, **dict.fromkeys(KEYS, True))
REPORT = json.dumps(REPORT_DATA, ensure_ascii=False)
STAGE = "WE_CUT_CANDIDATE_STAGE 13 native_transition.mp4"


def pass_log(report):
    return STAGE+"\nWE_CUT_CANDIDATE_PASS "+hashlib.sha256(report.encode("utf-8")).hexdigest()


def run_case(log, expected_status, expected_message, *, stage_timeout="1", report=REPORT, retrieval_fail=False):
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
            'if [[ "$1 $2" == "shell getprop" ]]; then echo 1; fi\n'
            'if [[ "$1 $2" == "logcat -d" ]]; then printf "%s\\n" "$FAKE_LOG"; fi\n'
            'if [[ "$1 $2" == "exec-out run-as" ]]; then\n'
            '  if [[ "$FAKE_RETRIEVAL_FAIL" == 1 ]]; then exit 1; fi\n'
            '  test "$3 $4 $5" = "com.wecut.we_cut cat app_flutter/wecut_candidate_qa_report.json" || exit 2\n'
            '  printf "%s" "$FAKE_REPORT"\n'
            'fi\n'
        )
        adb.chmod(0o755)
        calls = root / "calls"
        env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}",
                   FAKE_LOG=log, FAKE_REPORT=report, FAKE_CALLS=str(calls),
                   FAKE_RETRIEVAL_FAIL=str(int(retrieval_fail)),
                   WE_CUT_QA_STAGE_TIMEOUT_SECONDS=stage_timeout,
                   WE_CUT_QA_SUITE_TIMEOUT_SECONDS="8")
        process = subprocess.run(["bash", str(RUNNER)], cwd=root, env=env,
                                 capture_output=True, text=True, timeout=15)
        output = process.stdout + process.stderr
        assert process.returncode == expected_status, output
        assert expected_message in output, output
        if stage_timeout != "0":
            trace=calls.read_text()
            assert trace.count("shell am force-stop com.wecut.we_cut") == 2
            assert "shell run-as com.wecut.we_cut rm -f app_flutter/wecut_candidate_qa_report.json" in trace
            if expected_status==0:
                assert "exec-out run-as com.wecut.we_cut cat" in trace
                assert "long_fixture" in output


if __name__ == "__main__":
    assert len(REPORT.encode("utf-8"))>4096
    run_case(pass_log(REPORT),0,"Candidate Android runtime passed")
    run_case(f"{STAGE}\nWE_CUT_CANDIDATE_FAIL deliberate",1,"WE_CUT_CANDIDATE_FAIL deliberate")
    run_case(pass_log(REPORT),1,"SHA-256 mismatch",report=REPORT[:-100])
    run_case(pass_log("{"),1,"Candidate QA report rejected",report="{")
    run_case(pass_log("{}"),1,"Candidate QA report rejected",report="{}")
    failed=json.dumps(dict(REPORT_DATA,watermark=False))
    run_case(pass_log(failed),1,"Missing or failed feature evidence",report=failed)
    failed=json.dumps(dict(REPORT_DATA,effect_cases=["light"]))
    run_case(pass_log(failed),1,"Incomplete effect coverage",report=failed)
    run_case(pass_log(REPORT),1,"Could not retrieve complete candidate report",retrieval_fail=True)
    run_case(f"{STAGE}\nWE_CUT_CANDIDATE_PASS invalid",1,"Invalid candidate report marker")
    run_case(STAGE,1,"Candidate stage timed out: 13 native_transition.mp4")
    run_case("",1,"Candidate stage timed out: startup (no Flutter stage received)")
    run_case("",2,"Invalid QA timeout",stage_timeout="0")
    print("Candidate watchdog: 12 cases passed, including a complete long UTF-8 report and integrity/retrieval failures")
