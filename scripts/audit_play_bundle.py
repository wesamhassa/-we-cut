#!/usr/bin/env python3
"""Read-only AAB/universal APK evidence; no package leaves the runner."""
import argparse
import hashlib
import json
import re
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

ANDROID = "{http://schemas.android.com/apk/res/android}"
NATIVE = re.compile(r"lib/(arm64-v8a|armeabi-v7a|x86_64)/[^/]+\.so")

def native_rows(path, prefix=""):
    out = {}
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():
            if not n.startswith(prefix) or not NATIVE.fullmatch(n[len(prefix):]):
                continue
            key = n[len(prefix):]
            if key in out:
                raise ValueError("Duplicate native entry: " + key)
            with z.open(n) as f:
                out[key] = {"bytes": z.getinfo(n).file_size, "sha256": hashlib.file_digest(f, "sha256").hexdigest()}
    if {n.split("/")[1] for n in out} != {"arm64-v8a", "armeabi-v7a", "x86_64"}:
        raise ValueError("Unexpected native ABI set")
    return out

def verify_manifest(path):
    root = ET.parse(path).getroot()
    sdk = root.find("uses-sdk")
    app = root.find("application")
    assert root.attrib["package"] == "com.wecut.we_cut", "Package changed"
    assert root.get(ANDROID + "versionCode") == "4204", "Play build code mismatch"
    assert root.get(ANDROID + "versionName") == "3.0.0", "Version name changed"
    assert sdk is not None and int(sdk.attrib[ANDROID + "targetSdkVersion"]) >= 36, "Google Play target API requirement not met"
    assert app is not None and app.get(ANDROID + "allowBackup") == "false" and app.get(ANDROID + "usesCleartextTraffic") == "false"
    perms = {p.get(ANDROID+"name") for p in root.findall("uses-permission")}
    assert "android.permission.REQUEST_INSTALL_PACKAGES" not in perms, "External package installation permission not allowed in this Play candidate"
    print("PLAY_MANIFEST_VERIFIED", json.dumps({"package":root.attrib["package"],"version_code":4204,"target_sdk":int(sdk.attrib[ANDROID+"targetSdkVersion"]),"permissions":sorted(perms)}))

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--bundle",type=Path,required=True)
    p.add_argument("--apk",type=Path,required=True)
    p.add_argument("--baseline",type=Path,required=True)
    p.add_argument("--manifest",type=Path,required=True)
    p.add_argument("--notices",type=Path,required=True)
    args=p.parse_args()
    verify_manifest(args.manifest)
    actual=native_rows(args.bundle,"base/")
    universal=native_rows(args.apk)
    assert actual==universal,"AAB and locally generated universal APK native payload differ"
    baseline_doc=json.loads(args.baseline.read_text())
    baseline={x["path"]:{"bytes":x["bytes"],"sha256":x["sha256"]} for x in baseline_doc["native_libraries"]}
    assert set(baseline)==set(actual),"Native library names/ABI coverage changed"
    changed=[n for n in sorted(actual) if actual[n]!=baseline[n]]
    unexpected=[n for n in changed if not n.endswith("/libapp.so")]
    assert not unexpected, "Non-app native binary changed: "+str(unexpected)
    sources = [f for f in args.notices.rglob("*") if f.is_file()]
    assert len(sources)>=72,"Missing prepared notice files"
    for path, prefix in ((args.bundle,"base/"),(args.apk,"")):
        with zipfile.ZipFile(path) as z:
            for f in sources:
                name=prefix+"assets/wecut_ffmpeg_notices/"+f.relative_to(args.notices).as_posix()
                assert z.namelist().count(name)==1 and z.read(name)==f.read_bytes(),"Missing/mismatched notice: "+name
    print("PLAY_NATIVE_EVIDENCE",json.dumps({"native_libraries":len(actual),"changed_app_libraries":changed,"unchanged":len(actual)-len(changed),"verified_notice_files":len(sources),"bundle_bytes":args.bundle.stat().st_size,"universal_apk_bytes":args.apk.stat().st_size,"limitation":"Debug-signed technical evidence only; app code changed for Play update route; no Play approval or commercial rights."}))

if __name__=="__main__":
    main()
