#!/usr/bin/env python3
import copy
import importlib.util
from pathlib import Path

spec=importlib.util.spec_from_file_location("gate",Path(__file__).resolve().parents[1]/"scripts/validate_high_resolution_report.py")
gate=importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
rows=[]
for h,w,n,k in [(1080,1920,4,8000),(2160,3840,60,24000)]:
    for automatic in (False,True):
        rows.append(dict(height=h,width=w,fps=30,video_kbps=k,frames=n*30,samples=n*48000,
            auto=automatic,hardware_attempted=automatic,engine="ffmpeg",fast_start=True,
            ssim=.99,min_frame_ssim=.96,elapsed_ms=n*1000,duration_ms=n*1000,bytes=123456,
            real_time_factor=1.0,watermark_ink=[5000]*(3 if h==1080 else 5),
            audio_windows=[dict(tone=.998,gain=1.0) for _ in range(n)],source_sdr_eligible=True,
            optimized_watermark=True,peak_rss_before_kib=100,peak_rss_after_kib=200,
            source_sha256=('a' if h==1080 else 'b')*64,encoder_threads=2,
            source_audio_rms=.088,source_audio_tone_energy=.999,audio_tone_energy=.998,audio_gain_ratio=1.0,
            rss_baseline_kib=100,rss_sampled_peak_kib=150,rss_samples=10))
report=dict(encoder="libx264",high_resolution=dict(rows=rows,fixture_recipe=3,uhd_seconds=60,active_4k_cancellation=True,source_unchanged=True))
gate.validate(report)
candidate=copy.deepcopy(report)
candidate["encoder"]="libopenh264"
for row in candidate["high_resolution"]["rows"]:
    row.update(encoder_threads=1)
gate.validate(candidate)
hardware=copy.deepcopy(report)
hardware["high_resolution"]["rows"][1].update(engine="media3",optimized_watermark=False,encoder_threads=0)
gate.validate(hardware)
manifest=dict(recipe=3,fixtures=[dict(height=1080,seconds=4,frames=120,sha256="a"*64),
    dict(height=2160,seconds=60,frames=1800,sha256="b"*64)])
gate.validate(report,manifest)
bad_manifest=copy.deepcopy(manifest)
bad_manifest["fixtures"][1]["sha256"]="c"*64
try:
    gate.validate(report,bad_manifest)
except ValueError:
    pass
else:
    raise AssertionError("Different host source accepted")
rejections=[
    lambda e:e["rows"].pop(),
    lambda e:e["rows"].__setitem__(3,copy.deepcopy(e["rows"][2])),
    lambda e:e["rows"][2].update(width=1920),
    lambda e:e["rows"][2].update(frames=1799),
    lambda e:e["rows"][2]["audio_windows"][-1].update(tone=.05),
    lambda e:e["rows"][2]["audio_windows"][30].update(gain=.70),
    lambda e:e["rows"][2]["audio_windows"].pop(),
    lambda e:e["rows"][2]["watermark_ink"].pop(),
    lambda e:e.update(uhd_seconds=6),
    lambda e:e["rows"][2].update(source_sha256="0"*64),
    lambda e:e["rows"][2].update(source_sha256="bad"),
    lambda e:e["rows"][2].update(encoder_threads=8),
    lambda e:e["rows"][2].update(rss_sampled_peak_kib=99),
    lambda e:e.update(fixture_recipe=1),
    lambda e:e["rows"][2].update(samples=100),
    lambda e:e["rows"][2].update(source_audio_rms=0),
    lambda e:e["rows"][2].update(audio_tone_energy=.01),
    lambda e:e["rows"][2].update(audio_gain_ratio=.5),
    lambda e:e["rows"][2].update(audio_gain_ratio=float("nan")),
    lambda e:e["rows"][2].update(ssim=.89),
    lambda e:e["rows"][2].update(min_frame_ssim=.84),
    lambda e:e["rows"][2].update(ssim=float("nan")),
    lambda e:e["rows"][2].update(watermark_ink=[5000]*4+[0]),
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
print(f"High-resolution report gate: 4 accepted, {len(rejections)+1} rejected.")
