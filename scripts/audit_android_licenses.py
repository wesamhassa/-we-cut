#!/usr/bin/env python3
"""Evidence from the actual resolved Gradle Maven cache, not a license verdict.

Read-only. Neither dependencies nor APKs are uploaded or copied out of CI.
"""
import argparse
import hashlib
import json
import re
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path, PurePosixPath

COORD = re.compile(r"^[A-Za-z0-9_.+\-]+:[A-Za-z0-9_.+\-]+:[A-Za-z0-9_.+\-]+$")
ENTRY = re.compile(r"^(LICENSE|LICENCE|NOTICE|COPYING)([._-].*)?$", re.I)
LIMIT = 2 * 1024 * 1024

def sha(data):
    return hashlib.sha256(data).hexdigest()

def file_sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def resolved_coordinates(graph):
    selected = set()
    for line in graph.splitlines():
        match = re.search(r"(?:\+---|\\---)\s+([^\s]+)(?:\s+->\s+([^\s]+))?", line)
        if not match:
            continue
        if " FAILED" in line:
            raise ValueError("Unresolved Gradle dependency")
        old, target = match.groups()
        if old == "project":
            continue
        if target:
            if target.count(":") == 2:
                old = target
            elif ":" in old:
                old = ":".join(old.split(":")[:2] + [target])
        if COORD.fullmatch(old):
            selected.add(old)
    if not selected:
        raise ValueError("No resolved Maven coordinates")
    return sorted(selected)

def pom_evidence(path):
    root = ET.parse(path).getroot()
    def value(node, key):
        return (node.findtext("{*}" + key) or "").strip()
    parent=root.find("{*}parent")
    coordinate=":".join(value(parent,k) for k in ("groupId","artifactId","version")) if parent is not None else ""
    return {"sha256":file_sha(path), "parent":coordinate if COORD.fullmatch(coordinate) else None, "declared": [
        {"name":value(node,"name"),"url":value(node,"url")}
        for node in root.findall("./{*}licenses/{*}license")
    ], "scm": value(root.find("{*}scm"),"url") if root.find("{*}scm") is not None else ""}

def inherited_license(cache, coordinate, seen=None):
    """Follow only exact, uniquely cached parent POMs; never guess a version."""
    seen=set() if seen is None else set(seen)
    chain=[]
    while coordinate and coordinate not in seen and len(chain)<16:
        if not COORD.fullmatch(coordinate):
            break
        seen.add(coordinate)
        group,artifact,version=coordinate.split(":")
        matches=sorted((cache/group/artifact/version).glob("*/*.pom"))
        unique={file_sha(path): path for path in matches}
        if len(unique)!=1:
            break
        pom=pom_evidence(next(iter(unique.values())))
        chain.append({"coordinate":coordinate,**pom})
        if pom["declared"]:
            break
        coordinate=pom["parent"]
    return chain

def notice_entries(aar):
    rows = []
    text = []
    with zipfile.ZipFile(aar) as z:
        for item in sorted(z.infolist(), key=lambda x:x.filename):
            name=PurePosixPath(item.filename)
            if item.is_dir() or not (ENTRY.fullmatch(name.name) or
                                    "LICENSES" in {p.upper() for p in name.parts[:-1]}):
                continue
            if item.file_size > LIMIT:
                raise ValueError("Oversized notice file in " + aar.name)
            raw=z.read(item)
            rows.append({"path":item.filename,"bytes":len(raw),"sha256":sha(raw)})
            if name.name.upper().startswith("NOTICE") or "OPENH264" in name.name.upper():
                text.append(raw.decode("utf-8",errors="replace"))
    return rows, "\n".join(text)

def evidence(graph, cache, expected=None, require_notices=False):
    coords=resolved_coordinates(graph)
    if expected and expected not in coords:
        raise ValueError("Unexpected FFmpeg resolution; expected " + expected)
    modules=[]
    ffmpeg=[]
    for coord in coords:
        group,artifact,version=coord.split(":")
        folder=cache/group/artifact/version
        poms=sorted(folder.glob("*/*.pom"))
        declared=[pom_evidence(p) for p in poms]
        row={"coordinate":coord,"pom":sorted(declared,key=lambda x:x["sha256"]),
             "license_status":"declared" if any(p["declared"] for p in declared) else "unresolved"}
        if row["license_status"]=="unresolved":
            # Parent evidence is kept distinct from a license explicitly declared
            # on this artifact. Ambiguous child POMs remain unresolved.
            child_digests={p["sha256"] for p in declared}
            if len(child_digests)==1:
                chain=inherited_license(cache,declared[0]["parent"],{coord})
                row["parent_pom_evidence"]=chain
                if chain and chain[-1]["declared"]:
                    row["license_status"]="inherited"
            # Embedded notices are useful evidence, not automatic clearance.
            archives=[]
            for archive in sorted([*folder.glob("*/*.jar"),*folder.glob("*/*.aar")]):
                notices,_=notice_entries(archive)
                if notices:
                    archives.append({"file":archive.name,"sha256":file_sha(archive),"notices":notices})
            row["embedded_notice_evidence"]=archives
        modules.append(row)
        if group=="com.antonkarpenko" and artifact.startswith("ffmpeg-kit-"):
            archives=sorted(folder.glob("*/*.aar"))
            aars=[]
            for aar in archives:
                notices,notice_text=notice_entries(aar)
                aars.append({"file":aar.name,"sha256":file_sha(aar),"notices":notices,
                    "notice_text":notice_text[:65536], "notice_text_truncated":len(notice_text)>65536,
                    "openh264_named":"openh264" in notice_text.lower() or any("openh264" in n["path"].lower() for n in notices),
                    "notice_present":any(PurePosixPath(n["path"]).name.upper().startswith("NOTICE") for n in notices)})
            ffmpeg.append({"coordinate":coord,"archives":aars})
    if expected and (len(ffmpeg)!=1 or ffmpeg[0]["coordinate"]!=expected or
                     len(ffmpeg[0]["archives"])!=1):
        raise ValueError("Exact resolved FFmpeg AAR could not be uniquely verified")
    if require_notices:
        if not expected or not ffmpeg or not all(a["notice_present"] and a["openh264_named"]
                for wrapper in ffmpeg for a in wrapper["archives"]):
            raise ValueError("Candidate AAR notice or OpenH264 attribution missing; review required")
    return {"modules":modules, "ffmpeg_artifacts":ffmpeg,
            "declared_pom_licenses":sum(m["license_status"]=="declared" for m in modules),
            "inherited_pom_licenses":sum(m["license_status"]=="inherited" for m in modules),
            "unresolved_pom_licenses":sum(m["license_status"]=="unresolved" for m in modules),
            "limitations":["POM metadata is publisher-declared; absence or presence is not legal clearance",
                           "AAR notice files are hashed before packaging; their inclusion in an APK is not assumed",
                           "H.264 patent/distribution and LGPL source/relinkability need qualified review"]}

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--graph",type=Path,required=True)
    p.add_argument("--cache",type=Path,required=True)
    p.add_argument("--expected",required=True)
    p.add_argument("--require-notices",action="store_true")
    args=p.parse_args()
    report=evidence(args.graph.read_text(),args.cache,args.expected,args.require_notices)
    print(json.dumps(report,indent=2,ensure_ascii=False))
    print("Android license metadata:",report["declared_pom_licenses"],"declared;",
          report["inherited_pom_licenses"],"inherited;",
          report["unresolved_pom_licenses"],"unresolved. No legal approval.")
if __name__=="__main__":
    main()
