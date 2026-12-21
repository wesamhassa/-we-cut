#!/usr/bin/env python3
"""Read-only dependency and native payload inventory. No APK leaves the runner.

License files are evidence, not automatic legal determinations. The review
must be made by the owner against the resolved packages and native binaries.
"""
import argparse
import hashlib
import json
import re
import sys
import zipfile
from pathlib import Path
from urllib.parse import urljoin, urlparse, unquote

FULL_GPL = "ffmpeg_kit_flutter_new"
GPL_VARIANTS = {FULL_GPL, *(FULL_GPL + x for x in ("_min_gpl", "_https_gpl", "_full_gpl"))}

def digest(data):
    return hashlib.sha256(data).hexdigest()

def load_json(path):
    return json.loads(path.read_text(encoding="utf-8"))

def stable_json(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()

def package_root(config_path, uri):
    parsed = urlparse(urljoin(config_path.resolve().as_uri(), uri))
    if parsed.scheme != "file" or parsed.netloc not in ("", "localhost"):
        raise ValueError("Only local resolved package paths are supported")
    return Path(unquote(parsed.path))

def license_files(root):
    files = []
    for file in sorted(root.iterdir(), key=lambda p: p.name):
        name = file.name.upper()
        if file.is_file() and re.match(r"^(LICENSE|LICENCE|COPYING|NOTICE)([._-].*)?$", name):
            files.append({"name": file.name, "sha256": digest(file.read_bytes())})
    return files

def dart_inventory(deps, config_path):
    config = load_json(config_path)
    roots = {p["name"]: package_root(config_path, p["rootUri"]) for p in config["packages"]}
    rows = []
    for p in deps["packages"]:
        name = p["name"]
        if name == deps.get("root") or p.get("kind") == "root":
            continue
        if name not in roots:
            raise ValueError("Missing package config root: " + name)
        rows.append({
            "name": name, "version": p["version"], "kind": p.get("kind"),
            "source": p.get("source"), "dependencies": sorted(p.get("dependencies") or []),
            "license_files": license_files(roots[name]),
            "review": "GPL native components" if name in GPL_VARIANTS else "manual",
        })
    if not rows:
        raise ValueError("Empty package inventory")
    return sorted(rows, key=lambda p: p["name"])

def native_inventory(apk):
    paths = [apk] if isinstance(apk, Path) else list(apk)
    rows = []
    seen = set()
    abis = set()
    for path in paths:
        file_abis = set()
        with zipfile.ZipFile(path) as archive:
            for entry in sorted(archive.infolist(), key=lambda f: f.filename):
                if not re.fullmatch(r"lib/[^/]+/[^/]+\.so", entry.filename):
                    continue
                abi = entry.filename.split("/")[1]
                file_abis.add(abi)
                if entry.filename in seen:
                    raise ValueError("Duplicate native payload: " + entry.filename)
                seen.add(entry.filename)
                h = hashlib.sha256()
                with archive.open(entry) as stream:
                    for block in iter(lambda: stream.read(1024 * 1024), b""):
                        h.update(block)
                rows.append({"path": entry.filename, "bytes": entry.file_size, "sha256": h.hexdigest()})
        if len(paths)>1 and (len(file_abis)!=1 or abis.intersection(file_abis)):
            raise ValueError("Each ABI split must contain exactly one distinct architecture")
        abis.update(file_abis)
    if "arm64-v8a" not in abis:
        raise ValueError("No arm64 native libraries")
    if len(paths)>1 and abis != {"arm64-v8a","armeabi-v7a","x86_64"}:
        raise ValueError("Missing required split architectures")
    return sorted(rows,key=lambda row: row["path"])

def graph_coordinates(graph):
    # Gradle dependency text is a second evidence source, not a complete
    # Maven license/POM resolution. Keep exact selected path lines.
    lines = [line.strip() for line in graph.splitlines() if re.search(r"(?:\+---|\\---)\s+[^ ]+:[^ ]+", line)]
    if not lines:
        raise ValueError("No Maven dependency coordinates in Gradle report")
    if any(" FAILED" in line for line in lines):
        raise ValueError("Unresolved Android Gradle dependency")
    return sorted(set(lines))

def inventory(args):
    dart = dart_inventory(load_json(args.deps), args.config)
    natives = native_inventory(args.apk)
    coords = graph_coordinates(args.gradle.read_text(encoding="utf-8"))
    result = {
        "schema": 1,
        "lock_sha256": digest(args.lock.read_bytes()),
        "dart": dart,
        "android_gradle_dependency_lines": coords,
        "native_libraries": natives,
        "model": {"name": "MediaPipe Selfie Segmenter", "sha256": digest(args.model.read_bytes()),
                  "source": "https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Square",
                  "declared_license": "Apache-2.0"},
        "limitations": ["A license filename/digest is evidence, not an SPDX determination",
                        "Gradle text and native hashes do not enumerate every statically linked component",
                        "Font files, model rights, source offers, patents and distribution terms require review"],
    }
    if getattr(args, 'font_manifest', None) is not None:
        from audit_fonts import inventory as font_inventory
        paths = [args.apk] if isinstance(args.apk, Path) else args.apk
        result['font_assets'] = font_inventory(args.font_manifest, paths)
    if getattr(args, "gradle_cache", None) is not None:
        from audit_android_licenses import evidence
        result["android_license_evidence"] = evidence(args.gradle.read_text(encoding="utf-8"), args.gradle_cache,
            expected=args.ffmpeg_coordinate)
    result["inventory_sha256"] = digest(stable_json(result))
    return result

def review_errors(review, report=None):
    errors = []
    if review.get("status") != "approved":
        errors.append("Owner distribution/license review is not approved")
    if review.get("distribution") not in ("gpl-compatible", "proprietary-reviewed"):
        errors.append("Distribution strategy not established")
    for key in ("reviewed_by", "license_evidence", "source_compliance", "asset_compliance", "security_review", "device_qa"):
        if not isinstance(review.get(key), str) or not review[key].strip():
            errors.append("Missing review evidence: " + key)
    if report is not None:
        if review.get("inventory_sha256") != report["inventory_sha256"]:
            errors.append("Review does not match the exact dependency/native inventory")
        if review.get("distribution") == "proprietary-reviewed" and any(
            p["name"] in GPL_VARIANTS for p in report["dart"]
        ):
            errors.append("GPL FFmpeg variant remains in the proprietary build")
    return errors

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--review", type=Path, required=True)
    p.add_argument("--preflight", action="store_true")
    p.add_argument("--strict", action="store_true")
    p.add_argument("--apk", type=Path, action="append")
    p.add_argument("--font-manifest", type=Path)
    p.add_argument("--gradle-cache", type=Path)
    p.add_argument("--ffmpeg-coordinate")
    for name in ("deps", "config", "lock", "gradle", "model", "output"):
        p.add_argument("--" + name, type=Path)
    args = p.parse_args()
    review = load_json(args.review)
    if args.preflight:
        errors = review_errors(review)
        if errors:
            raise SystemExit("Final APK blocked: " + "; ".join(errors))
        return
    if any(getattr(args, name) is None for name in ("deps", "config", "lock", "gradle", "apk", "model", "output")):
        p.error("all inventory input/output paths are required")
    report = inventory(args)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    errors = review_errors(review, report)
    print("DEPENDENCY INVENTORY:", len(report["dart"]), "Dart packages,", len(report["native_libraries"]), "native libraries")
    for error in errors:
        print("RELEASE REVIEW PENDING:", error)
    if errors and args.strict:
        sys.exit("Final APK blocked by dependency/license review")

if __name__ == "__main__":
    main()
