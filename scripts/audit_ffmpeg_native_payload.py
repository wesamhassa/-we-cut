#!/usr/bin/env python3
"""Bind native APK payloads and packaged notices to the exact resolved AAR.

Read-only audit; preparation writes only generated candidate-app assets.
No APK is modified, downloaded, or uploaded.
"""
import argparse
import hashlib
import json
import re
import zipfile
from pathlib import Path, PurePosixPath
from audit_android_licenses import notice_entries, file_sha, COORD

PREFIX = "assets/wecut_ffmpeg_notices/"
CORE = {"libavcodec.so","libavformat.so","libavfilter.so","libavutil.so",
        "libffmpegkit.so","libffmpegkit_abidetect.so","libswresample.so","libswscale.so"}
NATIVE = re.compile(r"jni/(arm64-v8a|armeabi-v7a|x86_64|x86)/([^/]+\.so)")
APK_NATIVE = re.compile(r"lib/(arm64-v8a|armeabi-v7a|x86_64|x86)/([^/]+\.so)")
LIMIT = 8 * 1024 * 1024


def locate(cache, coordinate):
    if not COORD.fullmatch(coordinate) or not coordinate.startswith("com.antonkarpenko:ffmpeg-kit-"):
        raise ValueError("Invalid FFmpeg Maven coordinate")
    group, artifact, version=coordinate.split(":")
    files=sorted((cache/group/artifact/version).glob("*/*.aar"))
    if len(files)!=1:
        raise ValueError("Exact FFmpeg AAR could not be uniquely located")
    return files[0]


def notices(aar, coordinate):
    rows,text=notice_entries(aar)
    if sum(r["bytes"] for r in rows)>LIMIT:
        raise ValueError("FFmpeg notices exceed size limit")
    seen=set()
    for r in rows:
        name=r["path"]
        p=PurePosixPath(name)
        if p.is_absolute() or any(x in (".","..","") for x in name.split("/")) or "\\" in name or name in seen:
            raise ValueError("Unsafe or duplicate notice entry")
        seen.add(name)
    return {"coordinate":coordinate,"aar_sha256":file_sha(aar),
            "entries":rows,"notice_present":any(PurePosixPath(r["path"]).name.upper().startswith("NOTICE") for r in rows),
            "openh264_named":"openh264" in text.lower() or any("openh264" in r["path"].lower() for r in rows)}


def prepare(cache, coordinate, directory):
    aar=locate(cache,coordinate)
    manifest=notices(aar,coordinate)
    if not manifest["notice_present"] or not manifest["openh264_named"]:
        raise ValueError("Missing expected candidate NOTICE/OpenH264 evidence")
    if directory.exists():
        raise ValueError("Refuse to overwrite existing generated notice directory")
    directory.mkdir(parents=True)
    with zipfile.ZipFile(aar) as archive:
        for row in manifest["entries"]:
            target=directory/row["path"]
            target.parent.mkdir(parents=True,exist_ok=True)
            with archive.open(row["path"]) as source:
                raw=source.read()
            if hashlib.sha256(raw).hexdigest()!=row["sha256"]:
                raise ValueError("Notice bytes changed")
            target.write_bytes(raw)
    (directory/"manifest.json").write_text(json.dumps(manifest,sort_keys=True,ensure_ascii=False,indent=2)+"\n")
    return manifest


def entry_sha(z, name):
    with z.open(name) as stream:
        return hashlib.file_digest(stream,"sha256").hexdigest()


def audit(cache, coordinate, apk, require_notices=False):
    aar=locate(cache,coordinate)
    manifest=notices(aar,coordinate)
    with zipfile.ZipFile(aar) as src, zipfile.ZipFile(apk) as dst:
        for z in (src,dst):
            if len(set(z.namelist()))!=len(z.namelist()):
                raise ValueError("Duplicate archive entries")
        abi_set={m.group(1) for n in dst.namelist() if (m:=APK_NATIVE.fullmatch(n))}
        if len(abi_set)!=1:
            raise ValueError("Audit requires a single ABI APK")
        abi=next(iter(abi_set))
        native={m.group(2):n for n in src.namelist() if (m:=NATIVE.fullmatch(n)) and m.group(1)==abi and m.group(2)!="libc++_shared.so"}
        if not CORE.issubset(native):
            raise ValueError("Resolved AAR lacks expected FFmpeg core native libraries")
        rows=[]
        for name,path in sorted(native.items()):
            out=f"lib/{abi}/{name}"
            if out not in dst.namelist():
                raise ValueError("APK omitted a resolved FFmpeg library: "+out)
            a,b=entry_sha(src,path),entry_sha(dst,out)
            rows.append({"name":name,"aar_sha256":a,"apk_sha256":b,"identical":a==b})
        found=PREFIX+"manifest.json" in dst.namelist()
        verified=0
        if found:
            if json.loads(dst.read(PREFIX+"manifest.json"))!=manifest:
                raise ValueError("Packaged FFmpeg notice provenance manifest differs")
            for row in manifest["entries"]:
                path=PREFIX+row["path"]
                if path not in dst.namelist() or entry_sha(dst,path)!=row["sha256"]:
                    raise ValueError("Missing or changed packaged FFmpeg notice: "+path)
                verified+=1
        if require_notices and (not found or not manifest["notice_present"] or
                                not manifest["openh264_named"] or verified!=len(manifest["entries"])):
            raise ValueError("Candidate notices not fully preserved")
    return {"coordinate":coordinate,"aar_sha256":manifest["aar_sha256"],"apk":apk.name,
            "abi":abi,"native_rows":rows,"identical_native":sum(r["identical"] for r in rows),
            "different_native":sum(not r["identical"] for r in rows),
            "aar_notice_entries":len(manifest["entries"]),"verified_packaged_notice_entries":verified,
            "notice_raw_bytes":sum(r["bytes"] for r in manifest["entries"]),
            "limitation":"A differing native hash needs transform/provenance review; no legal clearance or patent conclusion."}


if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--cache",type=Path,required=True)
    p.add_argument("--coordinate",required=True)
    actions=p.add_mutually_exclusive_group(required=True)
    actions.add_argument("--prepare",type=Path)
    actions.add_argument("--apk",type=Path,action="append")
    p.add_argument("--require-notices",action="store_true")
    args=p.parse_args()
    if args.prepare:
        result=prepare(args.cache,args.coordinate,args.prepare)
        print("WE_CUT_FFMPEG_NOTICE_PREPARED "+json.dumps({"coordinate":result["coordinate"],"entries":len(result["entries"]),"bytes":sum(r["bytes"] for r in result["entries"])},sort_keys=True))
    else:
        for apk in args.apk:
            print("WE_CUT_FFMPEG_NATIVE_EVIDENCE "+json.dumps(audit(args.cache,args.coordinate,apk,args.require_notices),sort_keys=True))
