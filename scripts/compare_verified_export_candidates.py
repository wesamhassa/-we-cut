#!/usr/bin/env python3
"""Choose the smallest technically qualified compact APK, never approve a release."""
import argparse
import json
import re
from pathlib import Path
from validate_high_resolution_report import validate, require

# Provisional engineering bounds for relative visual fidelity, NOT a guarantee
# of perceptual equivalence. Both native QA/feature audits must still pass.
MAX_MEAN_DROP = .005
MAX_MINIMUM_DROP = .010


def packaged_size(evidence, commit):
    require(evidence["build_commit"] == commit, "Package/report commit mismatch")
    compact, standard = evidence["compact_bytes"], evidence["standard_bytes"]
    require(type(compact) is int and type(standard) is int and 0 < compact < standard,
            "Invalid compact download sizes")
    require(type(evidence["identical_native_libraries"]) is int and evidence["identical_native_libraries"]>=1 and
            type(evidence["identical_payload_entries"]) is int and evidence["identical_payload_entries"]>=1,
            "Missing identical payload evidence")
    groups=evidence["compact_groups"]
    require("ffmpeg" in groups and "flutter" in groups and "mediapipe" in groups and "assets" in groups,
            "Missing runtime payload groups")
    return compact


def select(stable, candidate, stable_package, candidate_package):
    commit = stable["build_commit"]
    require(type(commit) is str and re.fullmatch(r"[0-9a-f]{40}",commit) is not None
            and candidate["build_commit"]==commit, "Reports are not from the same commit")
    for report, encoder, notices in ((stable,"libx264",0),(candidate,"libopenh264",72)):
        require(report["status"]=="passed" and report["encoder"]==encoder and report["packaging"]=="compact",
                "Incorrect or unsuccessful Android report")
        require(report["native_notice_registry"] is True and report["native_notice_count"]==notices,
                "Unverified native notice registry")
        require(all(report[k] is True for k in ("arabic_text_aspect","arabic_text_overlay",
                "clean_output","pre_cancellation","source_unchanged")), "Missing existing QA evidence")
        validate(report)
    require(stable["high_resolution"]["uhd_seconds"]==candidate["high_resolution"]["uhd_seconds"],
            "Different lengths of endurance footage")
    size_stable=packaged_size(stable_package,commit)
    size_candidate=packaged_size(candidate_package,commit)
    keys=lambda r:{(x["height"],x["auto"]):x for x in r["high_resolution"]["rows"]}
    baseline, proposed=keys(stable),keys(candidate)
    rows=[]
    quality_pass=True
    for key,a in sorted(baseline.items()):
        b=proposed[key]
        require(a["source_sha256"]==b["source_sha256"], "Reference inputs differ; not a fair comparison")
        d_mean=a["ssim"]-b["ssim"]
        d_min=a["min_frame_ssim"]-b["min_frame_ssim"]
        ok=d_mean<=MAX_MEAN_DROP+1e-12 and d_min<=MAX_MINIMUM_DROP+1e-12
        quality_pass &= ok
        rows.append({"height":key[0],"automatic":key[1],"source_sha256":a["source_sha256"],
                     "stable_ssim":a["ssim"],"candidate_ssim":b["ssim"],
                     "mean_drop":d_mean,"minimum_drop":d_min,"relative_quality_gate":ok,
                     "stable_export_bytes":a["bytes"],"candidate_export_bytes":b["bytes"],
                     "stable_audio_gain_ratio":a["audio_gain_ratio"],"candidate_audio_gain_ratio":b["audio_gain_ratio"],
                     "stable_engine":a["engine"],"candidate_engine":b["engine"]})
    candidate_preferred=quality_pass and size_candidate<size_stable
    return {"build_commit":commit,"uhd_seconds":stable["high_resolution"]["uhd_seconds"],"scope":"technical download-size and relative high-resolution QA only",
            "technical_preference":"candidate_compact" if candidate_preferred else "stable_compact",
            "relative_quality_pass":quality_pass,"stable_compact_bytes":size_stable,
            "candidate_compact_bytes":size_candidate,"mean_drop_limit":MAX_MEAN_DROP,
            "minimum_frame_drop_limit":MAX_MINIMUM_DROP,"comparisons":rows,
            "release_approved":False,
            "limitations":["Emulator timings are not physical-device benchmarks.",
                           "Separate full native effects/transition coverage, real ARM64 testing, signing and legal/distribution decisions remain required."]}


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("stable_report","candidate_report","stable_package","candidate_package"):
        parser.add_argument(name,type=Path)
    args=parser.parse_args()
    try:
        result=select(*(json.loads(getattr(args,n).read_text()) for n in
            ("stable_report","candidate_report","stable_package","candidate_package")))
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.exit(1,f"Comparison rejected: {exc}\n")
    print(json.dumps(result,indent=2,sort_keys=True))
