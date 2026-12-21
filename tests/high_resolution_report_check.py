#!/usr/bin/env python3
import copy
import importlib.util
from pathlib import Path

spec=importlib.util.spec_from_file_location("gate",Path(__file__).resolve().parents[1]/"scripts/validate_high_resolution_report.py")
gate=importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
rows=[]
for h,w,n,k in [(1080,1920,4,8000),(2160,3840,2,24000)]:
    for automatic in (False,True):
        rows.append(dict(height=h,width=w,fps=30,video_kbps=k,frames=n*30,samples=n*48000,
            auto=automatic,hardware_attempted=automatic,engine="ffmpeg",fast_start=True,
            ssim=.99,min_frame_ssim=.96,elapsed_ms=n*1000,duration_ms=n*1000,bytes=123456,
            real_time_factor=1.0,watermark_ink=[5000]*3,source_sdr_eligible=True,
            optimized_watermark=True,peak_rss_before_kib=100,peak_rss_after_kib=200))
report=dict(encoder="libx264",high_resolution=dict(rows=rows,active_4k_cancellation=True,source_unchanged=True))
gate.validate(report)
candidate=copy.deepcopy(report)
candidate["encoder"]="libopenh264"
for row in candidate["high_resolution"]["rows"]:
    row.update(source_sdr_eligible=False,optimized_watermark=False)
gate.validate(candidate)
hardware=copy.deepcopy(report)
hardware["high_resolution"]["rows"][1].update(engine="media3",optimized_watermark=False)
gate.validate(hardware)
rejections=[
    lambda e:e["rows"].pop(),
    lambda e:e["rows"].__setitem__(3,copy.deepcopy(e["rows"][2])),
    lambda e:e["rows"][2].update(width=1920),
    lambda e:e["rows"][2].update(frames=59),
    lambda e:e["rows"][2].update(samples=100),
    lambda e:e["rows"][2].update(ssim=.89),
    lambda e:e["rows"][2].update(min_frame_ssim=.84),
    lambda e:e["rows"][2].update(ssim=float("nan")),
    lambda e:e["rows"][2].update(watermark_ink=[5000,0,5000]),
    lambda e:e["rows"][2].update(fast_start=False),
    lambda e:e["rows"][2].update(optimized_watermark=False),
    lambda e:e["rows"][2].update(hardware_attempted=True),
    lambda e:e["rows"][2].update(real_time_factor=999),
    lambda e:e["rows"][2].update(peak_rss_after_kib=50),
    lambda e:e.update(active_4k_cancellation=False),
    lambda e:e.update(source_unchanged=False),
]
for change in rejections:
    bad=copy.deepcopy(report)
    change(bad["high_resolution"])
    try:
        gate.validate(bad)
    except ValueError:
        continue
    raise AssertionError("Invalid report accepted")
print(f"High-resolution report gate: 3 accepted, {len(rejections)} rejected.")
