#!/usr/bin/env python3
"""Reject incomplete high-resolution Android evidence; never infer device speed."""
import json
import math
import re
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def validate(report, manifest=None):
    evidence = report["high_resolution"]
    require(evidence["fixture_recipe"] == 3, "Old or unknown high-resolution fixture recipe")
    length=evidence["uhd_seconds"]
    require(type(length) is int and length in (60,300,600), "Invalid endurance duration")
    fixture_hashes = {}
    if manifest is not None:
        require(manifest["recipe"] == 3, "Invalid host fixture manifest")
        require(len(manifest["fixtures"])==2 and all(r["seconds"]==(4 if r["height"]==1080 else length)
                and r["frames"]==r["seconds"]*30 for r in manifest["fixtures"]), "Wrong host duration")
        expected = {r["height"]:r["sha256"] for r in manifest["fixtures"]}
        require(set(expected)=={1080,2160}, "Incomplete host fixture manifest")
    require(evidence["active_4k_cancellation"] is True, "4K live cancellation missing")
    require(evidence["source_unchanged"] is True, "Source integrity missing")
    rows = evidence["rows"]
    require(type(rows) is list and len(rows) == 4, "Expected four high-resolution routes")
    seen = set()
    for row in rows:
        height, automatic = row["height"], row["auto"]
        require(type(height) is int and height in (1080, 2160) and type(automatic) is bool,
                "Invalid resolution/route")
        require((height, automatic) not in seen, "Duplicate resolution/route")
        seen.add((height, automatic))
        width, seconds, bitrate = (1920, 4, 8000) if height == 1080 else (3840, length, 24000)
        require(row["width"] == width and row["fps"] == 30 and row["video_kbps"] == bitrate,
                "Wrong video geometry/FPS/bitrate request")
        digest = row["source_sha256"]
        require(type(digest) is str and re.fullmatch(r"[0-9a-f]{64}",digest) is not None, "Missing source fingerprint")
        require(fixture_hashes.setdefault(height,digest)==digest, "Different inputs per route")
        if manifest is not None:
            require(expected[height]==digest, "Android source differs from host fixture")
        require(row["frames"] == seconds * 30, "Frame loss or unexpected frame count")
        require(type(row["samples"]) is int and abs(row["samples"] - seconds * 48000) < 4800,
                "Incorrect decoded audio duration")
        require(finite(row["source_audio_rms"]) and .05 < row["source_audio_rms"] < .15 and
                finite(row["source_audio_tone_energy"]) and .95 <= row["source_audio_tone_energy"] <= 1 and
                finite(row["audio_tone_energy"]) and .95 <= row["audio_tone_energy"] <= 1 and
                finite(row["audio_gain_ratio"]) and .95 <= row["audio_gain_ratio"] <= 1.05,
                "Missing or changed audio signal/amplitude")
        windows=row["audio_windows"]
        require(type(windows) is list and len(windows)==seconds and
                all(finite(w["tone"]) and .95<=w["tone"]<=1 and
                    finite(w["gain"]) and .95<=w["gain"]<=1.05 for w in windows)
                and windows[0]["tone"]==row["audio_tone_energy"]
                and windows[0]["gain"]==row["audio_gain_ratio"], "Missing or damaged audio window")
        require(row["hardware_attempted"] is automatic and row["engine"] in ("ffmpeg", "media3")
                and (automatic or row["engine"] == "ffmpeg"), "Undocumented engine/route")
        require(row["fast_start"] is True, "Missing MP4 fast-start")
        require(finite(row["ssim"]) and .90 <= row["ssim"] <= 1 and
                finite(row["min_frame_ssim"]) and .85 <= row["min_frame_ssim"] <= row["ssim"],
                "Insufficient visual quality")
        require(all(finite(row[k]) and row[k] > 0 for k in
                    ("elapsed_ms", "duration_ms", "bytes", "real_time_factor")), "Missing measurements")
        require(abs(row["duration_ms"] - seconds * 1000) < 150, "Incorrect media duration")
        require(abs(row["real_time_factor"] - row["elapsed_ms"] / row["duration_ms"]) < .001,
                "Inconsistent timing")
        ink = row["watermark_ink"]
        require(type(ink) is list and len(ink) == (3 if height==1080 else 5) and
                all(type(x) is int and width * height * .0002 < x < width * height * .2 for x in ink),
                "Missing mark at sampled frames")
        sdr = row["source_sdr_eligible"]
        require(type(sdr) is bool and row["optimized_watermark"] is (sdr and row["engine"] == "ffmpeg"),
                "Optimized SDR route evidence inconsistent")
        require(sdr, "Shared tagged fixture did not exercise SDR optimization")
        require(type(row["encoder_threads"]) is int and
                row["encoder_threads"] in ((1,2) if row["engine"]=="ffmpeg" else (0,)), "Unexpected thread policy")
        baseline, sampled, count = (row[k] for k in ("rss_baseline_kib","rss_sampled_peak_kib","rss_samples"))
        require(all(type(x) is int and x>=0 for x in (baseline,sampled,count)), "Invalid sampled RSS")
        require((count==0 and baseline==0 and sampled==0) or
                (count>=2 and sampled>=baseline>0), "Inconsistent sampled export RSS")
        for k in ("peak_rss_before_kib", "peak_rss_after_kib"):
            require(type(row[k]) is int and row[k] >= 0, "Invalid optional process memory measurement")
        before, after = row["peak_rss_before_kib"], row["peak_rss_after_kib"]
        if before and after:
            require(after >= before, "Process high-water mark regressed")
    require(seen == {(h, a) for h in (1080, 2160) for a in (False, True)}, "Incomplete route matrix")


if __name__ == "__main__":
    try:
        manifest = json.loads(Path(sys.argv[2]).read_text()) if len(sys.argv)>2 else None
        validate(json.loads(Path(sys.argv[1]).read_text()), manifest)
    except (ValueError, KeyError, IndexError, TypeError, OSError) as exc:
        sys.exit(f"High-resolution evidence rejected: {exc}")
    print("1080p/4K route, full-frame quality, watermark, audio and cancellation evidence verified.")
