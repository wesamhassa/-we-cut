#!/usr/bin/env python3
"""Reject incomplete high-resolution Android evidence; never infer device speed."""
import json
import math
import sys
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def finite(value):
    return type(value) in (int, float) and math.isfinite(value)


def validate(report):
    evidence = report["high_resolution"]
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
        width, seconds, bitrate = (1920, 4, 8000) if height == 1080 else (3840, 2, 24000)
        require(row["width"] == width and row["fps"] == 30 and row["video_kbps"] == bitrate,
                "Wrong video geometry/FPS/bitrate request")
        require(row["frames"] == seconds * 30, "Frame loss or unexpected frame count")
        require(type(row["samples"]) is int and abs(row["samples"] - seconds * 48000) < 4800,
                "Incorrect decoded audio duration")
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
        require(type(ink) is list and len(ink) == 3 and
                all(type(x) is int and width * height * .0002 < x < width * height * .2 for x in ink),
                "Missing mark at sampled frames")
        sdr = row["source_sdr_eligible"]
        require(type(sdr) is bool and row["optimized_watermark"] is (sdr and row["engine"] == "ffmpeg"),
                "Optimized SDR route evidence inconsistent")
        if report["encoder"] == "libx264":
            require(sdr, "Tagged x264 fixture did not exercise SDR optimization")
        for k in ("peak_rss_before_kib", "peak_rss_after_kib"):
            require(type(row[k]) is int and row[k] >= 0, "Invalid optional process memory measurement")
        before, after = row["peak_rss_before_kib"], row["peak_rss_after_kib"]
        if before and after:
            require(after >= before, "Process high-water mark regressed")
    require(seen == {(h, a) for h in (1080, 2160) for a in (False, True)}, "Incomplete route matrix")


if __name__ == "__main__":
    try:
        validate(json.loads(Path(sys.argv[1]).read_text()))
    except (ValueError, KeyError, IndexError, TypeError, OSError) as exc:
        sys.exit(f"High-resolution evidence rejected: {exc}")
    print("1080p/4K route, full-frame quality, watermark, audio and cancellation evidence verified.")
