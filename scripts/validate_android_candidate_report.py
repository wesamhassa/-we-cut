#!/usr/bin/env python3
"""Validate complete candidate QA evidence pulled from the isolated debug app.

A short log marker binds the report to its bytes. A marker alone cannot pass.
No reports or APKs are uploaded by this validator.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re

MAX_BYTES = 64 * 1024
EFFECTS = {"cinematic","warm","cool","monochrome","vintage","saturate","light","contrast","sharp","blur","vignette","grain"}
TRANSITIONS = {"cut","fade","black","white","wipeLeft","wipeRight","slideLeft","slideRight","circle","dissolve"}
SMART = {"balance","denoise_silent","denoise_audio","sharpen","combined","stabilize_deflicker","chroma"}
FORMATS = {"mov","mkv","avi","webm","mp3","m4a","wav","flac"}
FLAGS = ("effect","transition","proxy","layers","smart","timeline","watermark","lossless_mask",
         "person_composite","source_unchanged","platform_blur","timed_lut","filter_inventory_verified","native_notice_registry")


def require(value, label):
    if not value:
        raise ValueError(label)


def unique_pairs(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "Duplicate JSON key: " + key)
        result[key] = value
    return result


def exact_cases(rows, expected):
    return isinstance(rows, list) and len(rows) == len(expected) and set(rows) == expected


def number(n):
    return type(n) in (int, float) and math.isfinite(n)


def positive(n):
    return number(n) and n > 0


def quality(n, minimum):
    return number(n) and minimum <= n <= 1


def validated_report(path, digest):
    require(re.fullmatch(r"[0-9a-f]{64}", digest), "Invalid report SHA-256 marker")
    require(0 < path.stat().st_size <= MAX_BYTES, "Empty or oversized QA report")
    data = path.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digest, "QA report SHA-256 mismatch")
    r = json.loads(data, object_pairs_hook=unique_pairs,
                   parse_constant=lambda value: (_ for _ in ()).throw(ValueError("Invalid number: "+value)))
    require(type(r["schema"]) is int and r["schema"] == 1 and r["status"] == "passed", "Invalid QA report schema/status")
    require(re.match(r"^n?8\.1\.3(?:$|[-+ ])",r["native_ffmpeg_version"]), "Unexpected native FFmpeg version")
    require(type(r["filter_count"]) is int and r["filter_count"] >= 12, "Native filter inventory missing")
    require(r["native_notice_count"]==72 and r["native_notice_bytes"]==672371
            and r["native_notice_aar_sha256"]=="ddd0a2db9d5611bd28dd1a872f6bb54d501355f2e2416f1d7e2ccce21fa15354", "Missing visible native notice evidence")
    require(all(r[key] is True for key in FLAGS), "Missing or failed feature evidence")
    require(exact_cases(r["effect_cases"],EFFECTS), "Incomplete effect coverage")
    require(exact_cases(r["transition_cases"],TRANSITIONS), "Incomplete transition coverage")
    require(exact_cases(r["smart_cases"],SMART), "Incomplete smart feature coverage")
    exports=r["exports"]
    require(len(exports)==2 and {x["kbps"] for x in exports}=={1000,2500}, "Incomplete export evidence")
    for row in exports:
        require(quality(row["ssim"],.90) and 59<=row["frames"]<=61 and abs(row["samples"]-96000)<4800,
                "Export picture/audio evidence failed")
        require(positive(row["bytes"]) and positive(row["elapsed_ms"]), "Missing export measurements")
    implicit=r["implicit_quality"]
    require(implicit["target_kbps"]==667 and quality(implicit["ssim"],.90) and 59<=implicit["frames"]<=61,
            "Implicit quality evidence failed")
    require(positive(implicit["bytes"]) and positive(implicit["elapsed_ms"]), "Implicit export measurements missing")
    formats=r["formats"]
    require(exact_cases([x["format"] for x in formats],FORMATS), "Incomplete format evidence")
    for row in formats:
        require(positive(row["bytes"]) and positive(row["elapsed_ms"]), "Missing format measurements")
    benchmarks=r["benchmarks"]
    require(len(benchmarks)==2 and {x["repeat"] for x in benchmarks}=={1,2}, "Incomplete benchmark repetitions")
    for row in benchmarks:
        require(row["codec"]=="libopenh264" and row["width"]==1280 and row["height"]==720 and row["video_kbps"]==5000
                and 119<=row["frames"]<=121 and quality(row["ssim"],.85), "Benchmark codec/quality evidence failed")
        require(all(positive(row[k]) for k in ("bytes","duration_ms","elapsed_ms","real_time_factor")), "Missing benchmark measurements")
    noise=r["denoise_quality"]
    require(positive(noise["noisy_mse"]) and number(noise["denoised_mse"])
            and 0<=noise["denoised_mse"]<.9*noise["noisy_mse"], "Synthetic denoise evidence failed")
    return r


if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("report", type=Path)
    p.add_argument("sha256")
    args=p.parse_args()
    try:
        report=validated_report(args.report,args.sha256)
    except (ValueError, OSError, KeyError, TypeError, AttributeError) as error:
        p.exit(1, f"Candidate QA report rejected: {error}\n")
    print(json.dumps(report,indent=2,ensure_ascii=False,sort_keys=True))
