"""Install the project-pinned Android build prerequisites locally, then run USB QA."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

FLUTTER_VERSION = "3.50.3"
FLUTTER_REPO = "https://github.com/flutter/flutter.git"
CLI_URL = "https://dl.google.com/android/repository/commandlinetools-win-15859902_latest.zip"
CLI_SHA256 = "90ae805d20434428bffcb699c290860f19bb5f66a67e6b330067e3de801fb04a"
SDK_PACKAGES = ("platform-tools", "platforms;android-36", "build-tools;36.0.0", "ndk;28.2.13676358")
PROJECT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def find_command(name):
    command = shutil.which(name)
    require(command, f"{name} not found. Reopen the terminal after installing prerequisites.")
    return command


def run(*args, **kwargs):
    print("\n>", Path(args[0]).name, " ".join(map(str, args[1:2])), flush=True)
    subprocess.run([str(x) for x in args], check=True, **kwargs)


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def download(url, path, expected_hash):
    print("Downloading official Android command-line tools (about 156 MB)...", flush=True)
    with urllib.request.urlopen(url, timeout=90) as remote, path.open("wb") as local:
        shutil.copyfileobj(remote, local, 1024 * 1024)
    require(sha256(path) == expected_hash, "Android tools SHA-256 mismatch; refusing extraction.")


def cli_manager(sdk):
    latest = sdk / "cmdline-tools" / "latest"
    return latest / "bin" / "sdkmanager.bat"


def ensure_android_cli(sdk):
    manager = cli_manager(sdk)
    if manager.is_file():
        return manager
    latest = manager.parents[1]
    require(not latest.exists(), f"Existing incomplete SDK folder: {latest}. No files were overwritten.")
    sdk.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="wecut-sdk-", dir=sdk) as temp:
        directory = Path(temp)
        archive = directory / "tools.zip"
        download(CLI_URL, archive, CLI_SHA256)
        with zipfile.ZipFile(archive) as z:
            # A pinned official ZIP with an expected directory structure.
            z.extractall(directory)
        extracted = directory / "cmdline-tools"
        require((extracted / "bin" / "sdkmanager.bat").is_file(), "Invalid tools archive")
        latest.parent.mkdir(parents=True, exist_ok=True)
        extracted.rename(latest)
    return manager


def ensure_flutter(base, git):
    flutter = base / "flutter"
    launcher = flutter / "bin" / "flutter.bat"
    if not launcher.is_file():
        require(not flutter.exists(), f"Existing incomplete Flutter folder: {flutter}. No files were overwritten.")
        print(f"Downloading Flutter {FLUTTER_VERSION}...", flush=True)
        with tempfile.TemporaryDirectory(prefix="wecut-flutter-", dir=base) as temp:
            destination = Path(temp) / "flutter"
            run(git, "-c", "core.longpaths=true", "clone", "--depth", "1", "--branch",
                FLUTTER_VERSION, FLUTTER_REPO, destination)
            require((destination / "bin" / "flutter.bat").is_file(), "Flutter checkout incomplete")
            destination.rename(flutter)
    # Keep the project on the exact version used in successful CI.
    tag = subprocess.check_output([git, "-C", str(flutter), "describe", "--tags", "--exact-match"],
                                  text=True).strip()
    require(tag == FLUTTER_VERSION, f"Unexpected Flutter version: {tag}")
    return launcher


def configure_java():
    java = Path(find_command("java")).resolve()
    jdk = java.parent.parent
    require((jdk / "bin" / "javac.exe").is_file(), "Java JDK not found. Install a full JDK or correct its PATH.")
    os.environ["JAVA_HOME"] = str(jdk)
    os.environ["PATH"] = str(jdk / "bin") + os.pathsep + os.environ["PATH"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare-only", action="store_true", help="Install tools without running phone QA")
    parser.add_argument("--seconds", type=int, choices=(300, 600), default=300)
    args = parser.parse_args()
    require(os.name == "nt", "This launcher is for Windows. On Linux, use the existing SDK and phone_4k.py.")
    require(sys.version_info >= (3, 11), "Python 3.11 or newer is required.")
    git = find_command("git")
    find_command("ffmpeg")
    find_command("ffprobe")
    configure_java()
    base = Path.home() / "WE-CUT-SDK"
    base.mkdir(parents=True, exist_ok=True)
    print(f"Available PC storage: {shutil.disk_usage(base).free / (1024**3):.1f} GiB.", flush=True)
    print("The initial Flutter/Android SDK/NDK download is several GB. Keep free disk space and internet available.")
    sdk = base / "android"
    flutter = ensure_flutter(base, git)
    manager = ensure_android_cli(sdk)
    os.environ["ANDROID_HOME"] = str(sdk)
    os.environ["ANDROID_SDK_ROOT"] = str(sdk)
    os.environ["PATH"] = os.pathsep.join([str(flutter.parent), str(sdk / "platform-tools"),
                                         os.environ["PATH"]])
    # SDK licenses are presented to the owner for interactive acceptance.
    print("\nReview Android SDK licenses. Press y only if you agree.", flush=True)
    run(manager, f"--sdk_root={sdk}", "--licenses")
    run(manager, f"--sdk_root={sdk}", "--install", *SDK_PACKAGES)
    run(flutter, "--version")
    print("\nChecking USB phone and required tools...", flush=True)
    run(sys.executable, PROJECT / "scripts" / "phone_4k.py", "--seconds", str(args.seconds), "--check",
        cwd=PROJECT)
    if not args.prepare_only:
        print("\nStarting isolated local ARM64 QA. No APK upload.", flush=True)
        run(sys.executable, PROJECT / "scripts" / "phone_4k.py", "--seconds", str(args.seconds), cwd=PROJECT)
    else:
        print("SDK setup and USB preflight passed. No app installed.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit("Setup/test incomplete: " + str(exc))
