#!/usr/bin/env python3
import copy
import sys
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from compare_verified_export_candidates import select

sha="a"*40
def report(encoder,mean=.98,worst=.97):
    rows=[]
    for height,width,seconds,kbps in [(1080,1920,4,8000),(2160,3840,60,24000)]:
        for auto in (False,True):
            rows.append(dict(height=height,width=width,fps=30,video_kbps=kbps,frames=seconds*30,
                samples=seconds*48000,auto=auto,hardware_attempted=auto,engine="ffmpeg",
                fast_start=True,ssim=mean,min_frame_ssim=worst,elapsed_ms=seconds*1000,
                duration_ms=seconds*1000,bytes=100000,real_time_factor=1.0,watermark_ink=[5000]*(3 if height==1080 else 5),
                audio_windows=[dict(tone=.999,gain=1.0) for _ in range(seconds)],
                source_sdr_eligible=True,optimized_watermark=True,source_sha256=("a" if height==1080 else "b")*64,
                encoder_threads=2,rss_baseline_kib=100,rss_sampled_peak_kib=200,rss_samples=10,
                peak_rss_before_kib=100,peak_rss_after_kib=200,source_audio_rms=.088,
                source_audio_tone_energy=.999,audio_tone_energy=.999,audio_gain_ratio=1.0))
    return dict(build_commit=sha,status="passed",encoder=encoder,packaging="compact",
        native_notice_registry=True,native_notice_count=0 if encoder=="libx264" else 72,
        arabic_text_aspect=True,arabic_text_overlay=True,clean_output=True,pre_cancellation=True,
        source_unchanged=True,high_resolution=dict(fixture_recipe=3,uhd_seconds=60,rows=rows,
        active_4k_cancellation=True,source_unchanged=True))

def package(size):
    return dict(build_commit=sha,compact_bytes=size,standard_bytes=80000000,
                identical_native_libraries=15,identical_payload_entries=100,
                compact_groups={name:{} for name in ("ffmpeg","flutter","mediapipe","assets")})

stable=report("libx264")
candidate=report("libopenh264",.978,.968)
a,b=package(39154523),package(37722039)
result=select(stable,candidate,a,b)
assert result["technical_preference"]=="candidate_compact" and result["release_approved"] is False
assert select(stable,report("libopenh264",.97,.965),a,b)["technical_preference"]=="stable_compact"
assert select(stable,report("libopenh264",.979,.955),a,b)["technical_preference"]=="stable_compact"
assert select(stable,candidate,a,package(40000000))["technical_preference"]=="stable_compact"
mutations=[
    lambda s,c,a,b:c.update(build_commit="b"*40),
    lambda s,c,a,b:b.update(build_commit="c"*40),
    lambda s,c,a,b:c.update(status="failed"),
    lambda s,c,a,b:c.update(packaging="standard"),
    lambda s,c,a,b:c.update(native_notice_count=0),
    lambda s,c,a,b:[r.update(source_sha256="c"*64) for r in c["high_resolution"]["rows"] if r["height"]==2160],
    lambda s,c,a,b:c["high_resolution"]["rows"][0].update(audio_gain_ratio=.1),
    lambda s,c,a,b:b.update(identical_native_libraries=0),
    lambda s,c,a,b:b["compact_groups"].pop("mediapipe"),
    lambda s,c,a,b:b.update(compact_bytes=b["standard_bytes"]),
]
for mutate in mutations:
    cases=copy.deepcopy((stable,candidate,a,b))
    mutate(*cases)
    try:select(*cases)
    except ValueError:continue
    raise AssertionError("Invalid comparison accepted")
print(f"Candidate comparison: 4 valid choices, {len(mutations)} invalid inputs rejected; release stays locked.")
