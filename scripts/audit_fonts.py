#!/usr/bin/env python3
"""Verify vendored Arabic typography and exact APK asset bytes without network."""
import argparse
import hashlib
import json
import re
import zipfile
from pathlib import Path

def git_blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def inventory(manifest, apks=()):
    root = manifest.resolve().parent.parent
    data = json.loads(manifest.read_text(encoding="utf-8"))
    if data.get("schema") != 1 or len(data.get("files", [])) != 5:
        raise ValueError("Unexpected font manifest")
    records = []
    for item in data["files"]:
        path = item["path"]
        if not re.fullmatch(r"assets/fonts/[A-Za-z0-9.-]+", path):
            raise ValueError("Invalid asset path")
        raw = (root / path).read_bytes()
        if git_blob(raw) != item["git_blob_sha1"]:
            raise ValueError("Asset provenance mismatch: " + path)
        if item["license"] != "OFL-1.1":
            raise ValueError("Unknown font license")
        if path.endswith(".ttf") and raw[:4] != b"\x00\x01\x00\x00":
            raise ValueError("Invalid TrueType header: " + path)
        if path.endswith(".txt") and b"SIL OPEN FONT LICENSE" not in raw:
            raise ValueError("Missing OFL license text")
        for apk in apks:
            with zipfile.ZipFile(apk) as archive:
                if archive.read("assets/flutter_assets/" + path) != raw:
                    raise ValueError("Built font asset differs from verified source")
        records.append({**item, "sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)})
    for name in (root/"lib").rglob("*.dart"):
        if "package:google_fonts/" in name.read_text(encoding="utf-8"):
            raise ValueError("Runtime Google Fonts dependency still used: " + str(name))
    return sorted(records,key=lambda item:item["path"])

if __name__ == "__main__":
    p=argparse.ArgumentParser()
    p.add_argument("--manifest",type=Path,default=Path("docs/font_provenance.json"))
    p.add_argument("--apk",type=Path,action="append",default=[])
    args=p.parse_args()
    print(json.dumps(inventory(args.manifest,args.apk),indent=2))
    print("Bundled Cairo and Amiri fonts, license text, and requested APK asset bytes verified.")
