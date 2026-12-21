#!/usr/bin/env python3
"""Exact Flutter engine revision and packaged upstream license evidence."""
import argparse
import gzip
import hashlib
import io
import json
import re
import zipfile
from pathlib import Path
from audit_android_licenses import resolved_coordinates

REVISION = "95122026668d749d712dbdb069255e7385e5029f"
SOURCE_SHA = "89519eca6f7b9529b35bdddd623a58c3af06a88c458dbd6531ddb4675acf75a9"
SOURCE = Path(__file__).resolve().parents[1] / "docs/licenses/flutter-engine-95122026668/LICENSE"
ARTIFACTS = {"arm64_v8a_release","armeabi_v7a_release","x86_64_release","flutter_embedding_release"}
NOTICE = "assets/flutter_assets/NOTICES.Z"
LIMIT = 16 * 1024 * 1024


def digest(data):
    return hashlib.sha256(data).hexdigest()


def normalize(text):
    return " ".join(text.split())


def audit(graph, apks, source=SOURCE):
    license_bytes=source.read_bytes()
    if digest(license_bytes)!=SOURCE_SHA:
        raise ValueError("Pinned upstream Flutter license changed")
    exact_license=normalize(license_bytes.decode("utf-8"))
    coordinates=[c for c in resolved_coordinates(graph) if c.startswith("io.flutter:")]
    engine=[c for c in coordinates if c.split(":")[1] in ARTIFACTS]
    expected={f"io.flutter:{name}:1.0.0-{REVISION}" for name in ARTIFACTS}
    if set(engine)!=expected:
        raise ValueError("Flutter engine coordinates do not match pinned source revision")
    rows=[]
    for apk in apks:
        with zipfile.ZipFile(apk) as archive:
            if archive.namelist().count(NOTICE)!=1:
                raise ValueError("Missing or duplicate Flutter notices")
            entry=archive.getinfo(NOTICE)
            if entry.file_size>LIMIT:
                raise ValueError("Oversized compressed Flutter notices")
            raw=archive.read(entry)
            with gzip.GzipFile(fileobj=io.BytesIO(raw)) as stream:
                text=stream.read(LIMIT+1)
            if len(text)>LIMIT:
                raise ValueError("Oversized decompressed Flutter notices")
            normalized=normalize(text.decode("utf-8"))
            if exact_license not in normalized:
                raise ValueError("Exact upstream Flutter engine license absent from APK notices")
            if not all(marker.casefold() in normalized.casefold() for marker in ("Flutter Authors","Dart Authors","Skia")):
                raise ValueError("Expected runtime/graphics attribution evidence missing")
            rows.append({"apk":apk.name,"notice_sha256":digest(raw),"decompressed_bytes":len(text),
                         "exact_engine_license_found":True,"attribution_markers":["Flutter Authors","Dart Authors","Skia"]})
    return {"engine_revision":REVISION,"source_url":f"https://github.com/flutter/flutter/blob/{REVISION}/engine/src/flutter/LICENSE",
            "license_sha256":SOURCE_SHA,"maven_coordinates":sorted(engine),"packaged_notices":rows,
            "limitations":"Evidence for four unresolved POM coordinates; no automatic clearing of Maven metadata, individual native dependencies or distribution approval."}


if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--graph",type=Path,required=True)
    parser.add_argument("--apk",type=Path,action="append",required=True)
    args=parser.parse_args()
    print("WE_CUT_FLUTTER_LICENSE_EVIDENCE "+json.dumps(audit(args.graph.read_text(),args.apk),sort_keys=True))
