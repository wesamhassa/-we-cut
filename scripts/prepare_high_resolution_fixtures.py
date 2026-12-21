#!/usr/bin/env python3
"""Build the deterministic QA-only AVC/AAC fixtures outside the Android app."""
import argparse
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def checked(*args):
    return subprocess.check_output(args, text=True)


def validate_tracks(video, audio, width, height, seconds, path):
    expected = {"width":width,"height":height,"codec_name":"h264","pix_fmt":"yuv420p",
        "color_range":"tv","color_space":"bt709","color_transfer":"bt709","color_primaries":"bt709",
        "avg_frame_rate":"30/1","nb_frames":str(seconds*30)}
    problems = [f"video.{k}: expected {v!r}, got {video.get(k)!r}"
                for k,v in expected.items() if video.get(k)!=v]
    problems += [f"audio.{k}: expected {v!r}, got {audio.get(k)!r}"
                 for k,v in {"codec_name":"aac","sample_rate":"48000"}.items() if audio.get(k)!=v]
    for name, track in (("video",video),("audio",audio)):
        try:
            duration = float(track["duration"])
        except (KeyError,ValueError,TypeError):
            duration = float("nan")
        if not abs(duration-seconds)<=.05:
            problems.append(f"{name}.duration: expected {seconds}s, got {track.get('duration')!r}")
    if problems:
        raise ValueError(f"Invalid high-resolution fixture: {path}: " + "; ".join(problems))


def generate(directory, uhd_seconds=60):
    if uhd_seconds not in (60, 300, 600):
        raise ValueError("Unsupported UHD duration")
    directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=directory) as scratch:
        return _generate(directory,uhd_seconds,Path(scratch))


def _generate(directory, uhd_seconds, scratch):
    rows = []
    for height, width, seconds, kbps in ((1080,1920,4,8000),(2160,3840,uhd_seconds,24000)):
        path = directory / f"source_{height}.mp4"
        # Use a video-only seed and explicit six-second concat durations.
        # stream_loop of a muxed AAC/video seed can use the audio padding or
        # container duration for timestamp offsets, depending on FFmpeg version.
        segment = 6 if height == 2160 else seconds
        seed = scratch / "seed.mp4" if height == 2160 else path
        vf = (f"drawbox=x=0:y={height*3//4}:w=iw:h=ih-y:color=black:t=fill,"
              "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709")
        inputs = ["-f","lavfi","-i",f"testsrc2=s={width}x{height}:r=30:d={segment}"]
        audio_options = ["-an"] if height==2160 else ["-c:a","aac","-b:a","192k","-shortest"]
        if height!=2160:
            inputs += ["-f","lavfi","-i",f"sine=frequency=440:sample_rate=48000:duration={segment}"]
        subprocess.run(["ffmpeg","-v","error","-xerror","-y","-filter_threads","1",*inputs,
            "-vf",vf,"-c:v","libx264","-preset","veryfast","-b:v",f"{kbps}k",
            "-pix_fmt","yuv420p","-color_range","tv","-colorspace","bt709","-color_trc","bt709",
            "-color_primaries","bt709","-threads","2","-video_track_timescale","30000",
            *audio_options,"-movflags","+faststart","-fflags","+bitexact",str(seed)], check=True)
        if height == 2160:
            concat = scratch / "sequence.ffconcat"
            concat.write_text("ffconcat version 1.0\n" + ("file seed.mp4\nduration 6.000000\n"*(seconds//segment)),
                              encoding="ascii",newline="\n")
            subprocess.run(["ffmpeg","-v","error","-xerror","-y","-f","concat","-safe","1",
                "-i",str(concat),"-f","lavfi","-i",f"sine=frequency=440:sample_rate=48000:duration={seconds}",
                "-map","0:v:0","-map","1:a:0","-c:v","copy","-c:a","aac","-b:a","192k",
                "-video_track_timescale","30000","-movflags","+faststart","-fflags","+bitexact",str(path)],check=True)
            seed.unlink()
        data = json.loads(checked("ffprobe","-v","error","-show_streams","-of","json",str(path)))
        video = next(s for s in data["streams"] if s["codec_type"]=="video")
        audio = next(s for s in data["streams"] if s["codec_type"]=="audio")
        validate_tracks(video,audio,width,height,seconds,path)
        rows.append({"height":height,"width":width,"seconds":seconds,"frames":seconds*30,
                     "sha256":digest(path),"bytes":path.stat().st_size})
    manifest = {"recipe":3,"generator":checked("ffmpeg","-version").splitlines()[0],"fixtures":rows}
    (directory/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n")
    return manifest


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("directory",type=Path)
    parser.add_argument("--uhd-seconds",type=int,choices=(60,300,600),default=60)
    args=parser.parse_args()
    print(json.dumps(generate(args.directory,args.uhd_seconds),sort_keys=True))
