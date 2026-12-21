"""Isolated engine experiment; never alter the production lock or publish APKs."""
import argparse
import hashlib
import pathlib
import re
import zipfile

OLD = "ffmpeg_kit_flutter_new"
NEW = "ffmpeg_kit_flutter_new_full"
VERSION = "3.0.0"
BLOCKED = (b"--enable-gpl", b"--enable-nonfree", b"--enable-libx264",
           b"--enable-libx265", b"--enable-libvidstab", b"--enable-libxvid",
           b"--enable-librubberband")
CODECS = re.compile(r"\b(libx264|libx265|libxvid|vidstabdetect|vidstabtransform|rubberband)\b")

def migrate(root):
    pub = root / "pubspec.yaml"
    text, count = re.subn(r"(?m)^  " + OLD + r":.*$", f"  {NEW}: {VERSION}", pub.read_text())
    if count != 1:
        raise SystemExit("Unexpected production dependency declaration")
    pub.write_text(text)
    print("Candidate dependency:", NEW, VERSION)
    count = 0
    uncentralized = []
    for path in sorted((root / "lib").rglob("*.dart")):
        for i, line in enumerate(path.read_text().splitlines(), 1):
            for codec in sorted(set(CODECS.findall(line))):
                count += 1
                print(f"Feature migration required: {path.relative_to(root)}:{i}: {codec}")
                if path.name != "h264_encoder_policy.dart":
                    uncentralized.append(f"{path.relative_to(root)}:{i}: {codec}")
    print("Source GPL identifiers (stable policy remains available):", count)
    if (root / "lib/services/h264_encoder_policy.dart").exists() and uncentralized:
        raise SystemExit("Codec callsites outside isolated policy: " + ", ".join(uncentralized))
    for folder in ("lib", "tests", "test"):
        for path in (root / folder).rglob("*.dart"):
            source = path.read_text()
            updated = source.replace("package:" + OLD + "/", "package:" + NEW + "/")
            if source != updated:
                path.write_text(updated)
    print("Candidate only: compile with WE_CUT_LGPL_CANDIDATE=true; runtime tests and license review are required.")

def digest_file(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()

def audit(apk):
    with zipfile.ZipFile(apk) as z:
        libs = [n for n in z.namelist() if n.startswith("lib/") and n.endswith(".so")]
        if not libs or not all(n.startswith("lib/arm64-v8a/") for n in libs):
            raise SystemExit("Missing native libraries or unexpected ABI")
        avcodec = [n for n in libs if pathlib.PurePosixPath(n).name.startswith("libavcodec")]
        if not avcodec:
            raise SystemExit("Missing FFmpeg native codec binary")
        for n in libs:
            if re.search(r"lib(?:x264|x265|vidstab|xvid|rubberband)", n, re.I):
                raise SystemExit(f"Unexpected GPL dependency: {n}")
        flags = b" ".join(z.read(n) for n in avcodec)
        for flag in BLOCKED:
            if flag in flags:
                raise SystemExit(f"Unexpected configure flag: {flag.decode()}")
        if b"--enable-libopenh264" not in flags:
            raise SystemExit("Cannot establish OpenH264 configuration from native binary")
        print("Native configure evidence: OpenH264 enabled; forbidden configure flags not observed")
        for n in avcodec:
            print(n, hashlib.sha256(z.read(n)).hexdigest())
    print("Local candidate APK bytes:", apk.stat().st_size, "SHA256:", digest_file(apk))
    print("Binary evidence is not a complete license review or runtime feature test.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--prepare", type=pathlib.Path)
    parser.add_argument("--audit", type=pathlib.Path)
    opts = parser.parse_args()
    if (opts.prepare is None) == (opts.audit is None):
        parser.error("Choose exactly one mode")
    if opts.prepare is not None:
        migrate(opts.prepare)
    else:
        audit(opts.audit)
