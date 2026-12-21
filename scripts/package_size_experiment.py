#!/usr/bin/env python3
"""Compare two signed, independently built ARM64 APKs; never rewrite or upload."""
import argparse
import hashlib
import json
import os
import re
import zipfile
from pathlib import Path

NATIVE = re.compile(r"lib/([^/]+)/[^/]+\.so")
DEX = re.compile(r"classes(?:[0-9]+)?\.dex")


def inventory(path, expected_abi='arm64-v8a'):
    payload, groups, libs = {}, {}, []
    with zipfile.ZipFile(path) as apk:
        names = set()
        for entry in apk.infolist():
            if entry.filename in names:
                raise ValueError("Duplicate ZIP entry: " + entry.filename)
            names.add(entry.filename)
            name = entry.filename
            if entry.is_dir():
                continue
            native = NATIVE.fullmatch(name)
            if native:
                if native.group(1) != expected_abi:
                    raise ValueError("Unexpected ABI: " + native.group(1))
                lib = name.rsplit("/", 1)[1]
                group = ("ffmpeg" if lib.startswith(("libav", "libsw", "libffmpegkit"))
                         else "mediapipe" if lib.startswith("libmediapipe")
                         else "flutter" if lib in ("libapp.so", "libflutter.so")
                         else "other_native")
                libs.append((name, entry.file_size, entry.compress_type))
            elif name.startswith("assets/"):
                group = "assets"
            elif DEX.fullmatch(name):
                group = "dex"
            else:
                group = "resources_and_other"
            row = groups.setdefault(group, {"entries": 0, "raw_bytes": 0, "zip_bytes": 0})
            row["entries"] += 1
            row["raw_bytes"] += entry.file_size
            row["zip_bytes"] += entry.compress_size
            # Native/model/fonts/code must be byte-identical; manifest and signing
            # metadata are allowed to change when packaging mode changes.
            if native or group in ("assets", "dex"):
                with apk.open(entry) as f:
                    payload[name] = hashlib.file_digest(f, "sha256").hexdigest()
    if not libs or not any(n.startswith("assets/") for n in payload) or not any(DEX.fullmatch(n) for n in payload):
        raise ValueError("Incomplete APK payload")
    return {"apk_bytes": path.stat().st_size, "groups": groups, "payload": payload, "libs": libs}


def verify_packaging(path, abi, compressed):
    data=inventory(path,abi)
    expected=zipfile.ZIP_DEFLATED if compressed else zipfile.ZIP_STORED
    if not all(method==expected for _,_,method in data["libs"]):
        raise ValueError("Native packaging mode did not match request")
    return {"apk_bytes":data["apk_bytes"], "abi":abi, "compressed":compressed,
            "native_libraries":len(data["libs"]),
            "native_raw_bytes":sum(size for _,size,_ in data["libs"])}

def compare(standard, compact):
    a, b = inventory(standard), inventory(compact)
    if a["payload"] != b["payload"]:
        changed = sorted(n for n in (a["payload"].keys() | b["payload"].keys())
                         if a["payload"].get(n) != b["payload"].get(n))
        raise ValueError("Packaging changed native, asset or DEX payload: " + ", ".join(changed))
    if not all(method == zipfile.ZIP_STORED for _, _, method in a["libs"]):
        raise ValueError("Standard baseline must store every native library uncompressed")
    if not all(method == zipfile.ZIP_DEFLATED for _, _, method in b["libs"]):
        raise ValueError("Experimental package must compress every native library")
    native_bytes = sum(size for _, size, _ in b["libs"])
    saved = a["apk_bytes"] - b["apk_bytes"]
    if saved <= 0:
        raise ValueError("Compressed APK did not reduce download bytes")
    return {
        "standard_bytes": a["apk_bytes"], "compact_bytes": b["apk_bytes"],
        "download_savings_bytes": saved, "download_savings_pct": 100 * saved / a["apk_bytes"],
        "identical_payload_entries": len(a["payload"]), "identical_native_libraries": len(a["libs"]),
        "extracted_native_bytes": native_bytes,
        "compact_apk_plus_extracted_native_bytes": b["apk_bytes"] + native_bytes,
        "standard_groups": a["groups"], "compact_groups": b["groups"],
        "limitation": "APK plus extracted libraries is a storage estimate, not measured device installation footprint; runtime, startup and installation tests remain required.",
    }


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("standard", type=Path)
    p.add_argument("compact", type=Path, nargs="?")
    p.add_argument("--verify-mode", choices=["standard","compact"])
    p.add_argument("--abi", default="arm64-v8a")
    args = p.parse_args()
    if args.verify_mode:
        if args.compact is not None:p.error("Provide one APK with --verify-mode")
        print("WE_CUT_PACKAGING_MODE "+json.dumps(verify_packaging(args.standard,args.abi,args.verify_mode=="compact"),sort_keys=True))
    else:
        if args.compact is None:p.error("Provide both APKs for comparison")
        result=compare(args.standard,args.compact)
        commit=os.environ.get("GITHUB_SHA")
        if commit is not None:
            if not re.fullmatch(r"[0-9a-f]{40}",commit):
                raise ValueError("Invalid GitHub build commit")
            result["build_commit"]=commit
        print("WE_CUT_PACKAGING_COMPARISON " + json.dumps(result, sort_keys=True))
