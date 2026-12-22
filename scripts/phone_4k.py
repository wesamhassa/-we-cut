"""Local USB QA for WE CUT. No cloud test service, APK upload or production install."""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time

from package_size_experiment import verify_packaging
from prepare_high_resolution_fixtures import digest, generate
from validate_high_resolution_report import require, validate

ROOT = Path(__file__).resolve().parents[1]
MAIN = "com.wecut.we_cut"
INPUT = "app_flutter/WE_CUT/qa-input"
REPORT = "app_flutter/WE_CUT/qa/report.json"
AAR = "com.antonkarpenko:ffmpeg-kit-full:2.3.0"


class Usb:
    def __init__(self, executable):
        self.adb = executable
        self.serial = None

    def run(self, *args, timeout=30, stdin=None, allow_failure=False):
        selector = ["-s", self.serial] if self.serial else ["-d"]
        result = subprocess.run([self.adb, *selector, *args], stdin=stdin,
                                timeout=timeout, capture_output=True)
        if result.returncode and not allow_failure:
            raise ValueError("USB command failed: " + args[0] + ". Check the cable, unlock the phone and allow USB debugging.")
        return result.stdout.decode("utf-8", errors="replace").strip()

    def connect(self):
        require(self.run("get-state")=="device","Connect exactly one authorized USB phone")
        serial=self.run("get-serialno")
        require(re.fullmatch(r"[a-zA-Z0-9_.-]+",serial) and serial!="unknown"
                and not serial.startswith("emulator-"),"USB transport required")
        self.serial=serial

    def inspect(self,seconds):
        props={name:self.run("shell","getprop","ro."+name) for name in
               ("product.cpu.abi","product.model","product.manufacturer","build.version.sdk",
                "kernel.qemu","boot.qemu","hardware","product.device")}
        require(props["product.cpu.abi"]=="arm64-v8a" and int(props["build.version.sdk"])>=24,
                "Needs ARM64 Android SDK 24 or newer")
        require(props["kernel.qemu"] in ("","0") and props["boot.qemu"] in ("","0")
                and props["product.model"] and props["hardware"]
                and not re.search("ranchu|goldfish|emulator|generic|sdk_gphone|cuttlefish|vbox",
                                  " ".join(props.values()),re.I),"Emulator or incomplete phone identity")
        space=self.run("shell","df","-k","/data").splitlines()[-1].split()
        require(len(space)>=6 and space[-3].isdigit(),"Cannot determine available storage")
        free=int(space[-3])*1024
        # Two media copies, possible fast-start remux, debug APK, PCM and spare room.
        require(free>=seconds*11_000_000+1_500_000_000,"Not enough free space on the phone")
        return {"model":props["product.model"],"manufacturer":props["product.manufacturer"],
                "sdk":int(props["build.version.sdk"]),"abi":props["product.cpu.abi"],"free_before":free}

    @contextmanager
    def staging_file(self, path, expected):
        """ADB sync is binary-safe; avoid piping PC stdin through adb shell on Windows."""
        require(re.fullmatch(r"[0-9a-f]{64}",expected) and digest(path)==expected,
                "Host fixture changed: "+path.name)
        directory="/data/local/tmp/wecut-qa-"+secrets.token_hex(12)
        staged=directory+"/payload.bin"
        # mkdir (without -p) must succeed before we own this random directory.
        self.run("shell","mkdir",directory)
        try:
            self.run("push",str(path),staged,timeout=1200)
            self.verify_remote_hash(expected,path.name,"ADB staging",
                                    "exec-out","sha256sum",staged)
            yield staged
        finally:
            try:
                self.run("shell","rm","-f",staged)
                self.run("shell","rmdir",directory)
            except (ValueError,OSError,subprocess.TimeoutExpired):
                print("Temporary QA transfer cleanup incomplete; remove only:",directory,flush=True)

    def verify_remote_hash(self,expected,name,stage,*command):
        result=self.run(*command,timeout=240).split()
        actual=result[0] if result else "missing"
        require(actual==expected,f"USB transfer mismatch ({stage}, {name}): expected {expected}, got {actual}")

    def probe_binary_transfer(self):
        print("Checking binary USB sync before building...",flush=True)
        with tempfile.TemporaryDirectory(prefix="wecut_probe_") as tmp:
            path=Path(tmp)/"binary.bin"
            path.write_bytes(bytes(range(256))*256)  # includes CR/LF, NUL and 0x1a
            with self.staging_file(path,digest(path)):
                pass
        print("Binary USB sync verified.",flush=True)

    def push(self,package,fixtures,manifest):
        require(re.fullmatch(re.escape(MAIN)+r"\.qa[a-f0-9]{12}",package),"Refusing non-test package")
        rows=manifest["fixtures"]
        require(len(rows)==2 and {row["height"] for row in rows}=={1080,2160},"Invalid fixture set")
        self.run("shell","run-as",package,"mkdir","-p",INPUT)
        for row in rows:
            name="source_%d.mp4"%row["height"]
            path=fixtures/name
            print(f"Transferring {name} ({path.stat().st_size:,} bytes)...",flush=True)
            with self.staging_file(path,row["sha256"]) as staged:
                # The Android shell reads its own staging file. Only its child
                # run-as process writes the app-private file, with no PC stdin.
                target=INPUT+"/"+name
                self.run("shell","-T",f"cat {staged} | run-as {package} sh -c 'cat > {target}'",
                         stdin=subprocess.DEVNULL,timeout=1200)
                self.verify_remote_hash(row["sha256"],name,"app-private copy",
                                        "exec-out","run-as",package,"sha256sum",target)
            print(f"{name}: USB and app-private SHA-256 verified.",flush=True)

    def wait(self,package,limit):
        begin=time.monotonic()
        end=begin+limit
        next_heartbeat=begin+30
        previous=None
        while time.monotonic()<end:
            pid=self.run("shell","pidof","-s",package,allow_failure=True)
            require(pid.isdecimal(),"Test app exited. Check Android battery and memory limits.")
            # Read only this new process's Flutter markers. Never clear logcat.
            log=self.run("logcat","-d","--pid="+pid,"-t","120","-s","flutter:I")
            for line in log.splitlines():
                if "WE_CUT_QA_FAIL" in line:
                    raise ValueError(line.split("WE_CUT_QA_FAIL")[-1][:280])
            stage=[line.split("WE_CUT_QA_")[-1] for line in log.splitlines() if "WE_CUT_QA_" in line]
            if stage and stage[-1]!=previous:
                previous=stage[-1]
                print("Phone:",previous[:100],flush=True)
            now=time.monotonic()
            if "WE_CUT_QA_PASS" in log or now>=next_heartbeat:
                # A unique test package cannot have a previous run's report.
                # Recover the terminal result even if logcat rotated away PASS.
                raw=self.run("exec-out","run-as",package,"cat",REPORT,timeout=60,allow_failure=True)
                if raw:
                    try:
                        report=json.loads(raw)
                    except json.JSONDecodeError:
                        report=None
                    if isinstance(report,dict) and report.get("status")=="passed":
                        return report
                if now>=next_heartbeat:
                    print(f"Phone: waiting ({int(now-begin)}s elapsed); last stage: {previous or 'launch'}",flush=True)
                    next_heartbeat=now+30
            time.sleep(5)
        raise ValueError("Phone QA timeout")


def prepare_gradle(source,package):
    require(re.fullmatch(re.escape(MAIN)+r"\.qa[a-f0-9]{12}",package),"Invalid isolated ID")
    key='applicationId = "'+MAIN+'"'
    sdk='minSdk = flutter.minSdkVersion'
    require(source.count(key)==1 and source.count(sdk)==1,"Unexpected Android template")
    return source.replace(key,'applicationId = "'+package+'"').replace(sdk,"minSdk = 24")


def verify_identity(root,apk,package):
    # Check what was actually packaged, independently of Gradle edits.
    props=(root/"android/local.properties").read_text(encoding="utf-8")
    sdk=next(line[8:] for line in props.splitlines() if line.startswith("sdk.dir="))
    tools=Path(sdk.replace(chr(92)*2,"/").replace(chr(92)+":",":"))/"build-tools"
    candidates=sorted(tools.glob("*/aapt.exe" if os.name=="nt" else "*/aapt"),reverse=True)
    require(candidates,"Android build tools not found")
    info=subprocess.check_output([str(candidates[0]),"dump","badging",str(apk)],timeout=60)
    verify_badging(info.decode("utf-8",errors="replace"),package)


def verify_badging(info,package):
    require(re.fullmatch(re.escape(MAIN)+r"\.qa[a-f0-9]{12}",package)
            and info.startswith("package: name='"+package+"'")
            and "launchable-activity: name='"+MAIN+".MainActivity'" in info
            and "application-debuggable" in info, "Refusing unverified Android identity")


def build(root, package, seconds, candidate):
    for name in ("lib","scripts","tests","android/app/src/main","assets"):
        shutil.copytree(ROOT/name,root/name,ignore=shutil.ignore_patterns("__pycache__"))
    for name in ("pubspec.yaml","pubspec.lock"):
        shutil.copyfile(ROOT/name,root/name)
    flutter=shutil.which("flutter")
    def run(*args):
        subprocess.run(args,cwd=root,check=True,timeout=2700)
    def script(name,*args):
        run(sys.executable,"scripts/"+name+".py",*args)
    run(flutter,"create","--no-pub","--platforms=android","--project-name","we_cut","--org","com.wecut",".")
    require((root/"pubspec.yaml").read_bytes()==(ROOT/"pubspec.yaml").read_bytes(),"Flutter changed pubspec")
    shutil.copyfile(ROOT/"pubspec.lock",root/"pubspec.lock")
    gradle=root/"android/app/build.gradle.kts"
    gradle.write_text(prepare_gradle(gradle.read_text(encoding="utf-8"),package),encoding="utf-8")
    manifest=root/"android/app/src/main/AndroidManifest.xml"
    text=manifest.read_text(encoding="utf-8")
    require(text.count('android:name=".MainActivity"')==1,"Unexpected Flutter launcher")
    text=text.replace('android:name=".MainActivity"', 'android:name="'+MAIN+'.MainActivity"')
    text,n=re.subn(r'android:label="[^"]+"','android:label="WE CUT USB QA"',text,count=1)
    require(n==1,"Missing Android label")
    manifest.write_text(text,encoding="utf-8")
    # Namespace and activity class remain unchanged; only the unique install ID changes.
    activity=root/"android/app/src/main/kotlin/com/wecut/we_cut/MainActivity.kt"
    source=activity.read_text(encoding="utf-8")
    marker="super.configureFlutterEngine(flutterEngine)"
    require(source.count(marker)==1,"Activity setup missing")
    activity.write_text(source.replace(marker,marker+"\n        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)"),encoding="utf-8")
    script("harden_android_manifest","--isolated-qa")
    script("prepare_person_model")
    script("configure_compact_packaging",str(gradle))
    if candidate:
        script("lgpl_candidate","--prepare",".")
        run(flutter,"pub","get")
    else:
        run(flutter,"pub","get","--enforce-lockfile")
    flags=[flutter,"build","apk","--debug","--split-per-abi","--target-platform","android-arm64",
           "--no-pub","--target","tests/android_runtime_smoke.dart",
           "--dart-define=WE_CUT_QA_UHD_SECONDS="+str(seconds)]
    if candidate:
        flags.append("--dart-define=WE_CUT_LGPL_CANDIDATE=true")
    run(*flags)
    apk=root/"build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk"
    if candidate:
        cache=Path(os.environ.get("GRADLE_USER_HOME",Path.home()/".gradle"))/"caches/modules-2/files-2.1"
        common=["--cache",str(cache),"--coordinate",AAR]
        script("audit_ffmpeg_native_payload",*common,"--prepare","android/app/src/main/assets/wecut_ffmpeg_notices")
        run(*flags)
        script("audit_ffmpeg_native_payload",*common,"--apk",str(apk),"--require-notices")
        script("lgpl_candidate","--audit",str(apk))
    verify_packaging(apk,"arm64-v8a",True)
    verify_identity(root,apk,package)
    return apk


def verify(report,manifest,seconds,candidate):
    require(report["status"]=="passed" and report["encoder"]==("libopenh264" if candidate else "libx264")
            and report["native_notice_registry"] is True and report["native_notice_count"]==(72 if candidate else 0),
            "Wrong engine or missing notices")
    require(all(report[k] is True for k in ("source_unchanged","arabic_text_aspect","arabic_text_overlay",
                                          "pre_cancellation","clean_output")),"Failed basic QA")
    require(report["high_resolution"]["uhd_seconds"]==seconds,"Unexpected duration")
    validate(report,manifest)
    require(len(report["exports"])==4 and all(len(r["watermark_ink"])==3 and min(r["watermark_ink"])>10
                                             for r in report["exports"]),"Missing portrait or landscape logo")


def exercise(usb,apk,package,fixtures,manifest,seconds,candidate):
    require(re.fullmatch(re.escape(MAIN)+r"\.qa[a-f0-9]{12}",package),"Refusing non-test package")
    require(not usb.run("shell","pm","path",package,allow_failure=True),"Test ID already present")
    installed=False
    try:
        result=usb.run("install",str(apk),timeout=300)
        require("Success" in result and usb.run("shell","pm","path",package).startswith("package:"),
                "Isolated installation failed")
        installed=True
        usb.push(package,fixtures,manifest)
        usb.run("shell","am","start","-W","-n",package+"/"+MAIN+".MainActivity",timeout=90)
        report=usb.wait(package,3*3600)
        verify(report,manifest,seconds,candidate)
        return report
    finally:
        if installed:
            try:
                if "Success" not in usb.run("uninstall",package,timeout=120):
                    raise ValueError("Uninstall failed")
            except (ValueError,OSError,subprocess.TimeoutExpired):
                print("Remove only this temporary test package after reconnecting:",package)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seconds",type=int,choices=(300,600),default=300)
    parser.add_argument("--stable",action="store_true")
    parser.add_argument("--check",action="store_true",help="Read-only USB and tool preflight")
    args=parser.parse_args()
    os.environ["PYTHONUTF8"]="1"
    require(sys.version_info>=(3,11),"Use Python 3.11 or later")
    home=Path.home()
    adb=shutil.which("adb") or next((str(p) for p in (
        home/"ADB/platform-tools/adb.exe",home/"AppData/Local/Android/Sdk/platform-tools/adb.exe")
        if p.is_file()),None)
    require(adb,"ADB not found")
    usb=Usb(adb)
    usb.connect()
    device=usb.inspect(args.seconds)
    print("USB phone:",device,flush=True)
    missing=[name for name in ("flutter","ffmpeg","ffprobe","git") if not shutil.which(name)]
    require(not missing,"Missing local tools: "+", ".join(missing))
    if args.check:
        return
    usb.probe_binary_transfer()
    package=MAIN+".qa"+secrets.token_hex(6)
    with tempfile.TemporaryDirectory(prefix="wc4k_") as tmp:
        directory=Path(tmp)
        require(shutil.disk_usage(tmp).free>12_000_000_000,"Need 12 GB free for build and fixtures")
        print("Preparing and checking local 1080p/4K reference videos before building.",flush=True)
        fixtures=directory/"fixtures"
        manifest=generate(fixtures,args.seconds)
        print("Reference videos verified. Building temporary ARM64 QA locally. Keep USB connected.",flush=True)
        root=directory/"we_cut"
        apk=build(root,package,args.seconds,not args.stable)
        device=usb.inspect(args.seconds)
        print("Testing",package,"on USB. Keep the phone unlocked. Ctrl+C stops the run.",flush=True)
        report=exercise(usb,apk,package,fixtures,manifest,args.seconds,not args.stable)
        report.update(environment="USB ARM64 phone, debug QA, device properties checked",
                      device=device,packaging="compact",qa_apk_sha256=digest(apk),
                      dependencies_sha256=digest(root/"pubspec.lock"),release_approved=False)
        target=Path.cwd()/("WE-CUT-USB-"+report["encoder"]+"-"+time.strftime("%Y%m%d-%H%M%S")+".json")
        with target.open("x",encoding="utf-8") as out:
            json.dump(report,out,indent=2,ensure_ascii=False)
        print("PASS. Local report:",target)


if __name__=="__main__":
    try:
        main()
    except (ValueError,OSError,KeyError,TypeError,IndexError,StopIteration,subprocess.SubprocessError) as exc:
        sys.exit("Phone test incomplete: "+str(exc))
