"""Build and run a tiny isolated Android MediaCodec probe. Nothing is uploaded."""
import argparse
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
import zipfile

ROOT=Path(__file__).resolve().parents[1]
ACTIVITY="com.wecut.codecprobe.CodecProbe"
PREFIX="com.wecut.codecprobe.qa"
SOURCE=ROOT/"android/diagnostics/CodecProbe.java"

def require(ok,message):
    if not ok: raise ValueError(message)

def tool(path,name):
    for ext in ((".exe",".bat","") if os.name=="nt" else ("",)):
        f=path/(name+ext)
        if f.is_file(): return str(f)
    raise ValueError("Missing Android/JDK tool: "+name)

def run(*args,timeout=120,allow_failure=False):
    r=subprocess.run([str(a) for a in args],capture_output=True,timeout=timeout)
    if r.returncode and not allow_failure:
        raise ValueError(f"{Path(args[0]).name} failed: "+r.stderr.decode("utf-8",errors="replace")[-1600:])
    return r.stdout.decode("utf-8",errors="replace").strip()

def ver(path):
    return tuple(int(x) for x in re.findall(r"\d+",path.name))

def sdk_tools():
    home=Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or Path.home()/"WE-CUT-SDK"/"android")
    require(home.is_dir(),"Android SDK not found")
    platforms=sorted((p for p in (home/"platforms").glob("android-*") if re.fullmatch(r"android-\d+",p.name) and (p/"android.jar").is_file()),key=ver,reverse=True)
    require(platforms and ver(platforms[0])[0]>=29,"SDK platform 29 or newer required")
    builds=sorted((p for p in (home/"build-tools").iterdir() if p.is_dir() and re.fullmatch(r"\d+\.\d+\.\d+",p.name)),key=ver,reverse=True)
    require(builds,"Android build-tools missing")
    if os.environ.get("JAVA_HOME"):
        jbin=Path(os.environ["JAVA_HOME"])/"bin"
    else:
        javac=shutil.which("javac")
        require(javac,"JDK (javac) not found")
        jbin=Path(javac).resolve().parent
    return (str(platforms[0]/"android.jar"),builds[0],jbin,tool(home/"platform-tools","adb"))

def apk_build(work,package,android_jar,bt,jbin):
    require(re.fullmatch(re.escape(PREFIX)+r"[a-f0-9]{12}",package),"Invalid isolated package")
    require(SOURCE.is_file(),"Missing diagnostic Java file")
    manifest=work/"AndroidManifest.xml"
    manifest.write_text(f'''<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{package}">
    <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="35"/>
    <application android:label="WE CUT Codec QA" android:debuggable="true" android:allowBackup="false">
    <activity android:name="{ACTIVITY}" android:exported="true" android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
    </activity></application></manifest>''',encoding="utf-8")
    classes=work/"classes";classes.mkdir()
    dex=work/"dex";dex.mkdir()
    print("Compiling independent codec probe (no Flutter/Gradle build)...",flush=True)
    run(tool(jbin,"javac"),"--release","8","-encoding","UTF-8","-classpath",android_jar,"-d",classes,SOURCE)
    class_files=sorted(classes.rglob("*.class"))
    require(class_files,"Java compilation produced no classes")
    run(tool(bt,"d8"),"--lib",android_jar,"--min-api","29","--release","--output",dex,*class_files)
    raw=work/"unsigned.apk";aligned=work/"aligned.apk";apk=work/"probe.apk"
    run(tool(bt,"aapt2"),"link","-I",android_jar,"--manifest",manifest,"-o",raw)
    with zipfile.ZipFile(raw,"a",compression=zipfile.ZIP_STORED) as z:
        z.write(dex/"classes.dex","classes.dex")
    run(tool(bt,"zipalign"),"-f","4",raw,aligned)
    # Temporary non-production key; don't read or change the user's Android signing key.
    key=work/"probe.jks";password=secrets.token_hex(16)
    run(tool(jbin,"keytool"),"-genkeypair","-keystore",key,"-storetype","JKS","-storepass",password,
        "-keypass",password,"-alias","wecut-probe","-keyalg","RSA","-keysize","2048","-validity","1",
        "-dname","CN=Disposable WE CUT Codec Test")
    run(tool(bt,"apksigner"),"sign","--ks",key,"--ks-pass","pass:"+password,"--key-pass","pass:"+password,
        "--out",apk,aligned)
    run(tool(bt,"apksigner"),"verify",apk)
    badging=run(tool(bt,"aapt"),"dump","badging",apk)
    require(badging.startswith("package: name='"+package+"'") and "application-debuggable" in badging
            and "launchable-activity: name='"+ACTIVITY+"'" in badging,"Unexpected packaged identity")
    print("Verified disposable probe:",apk.stat().st_size,"bytes; not uploaded.",flush=True)
    return apk

def verify(report,device):
    require(report.get("schema")==1 and report.get("status")=="completed","Device diagnostic did not complete")
    require(report.get("model")==device["model"] and report.get("sdk")==device["sdk"],"Device report identity mismatch")
    rows=report.get("rows")
    require(isinstance(rows,list),"Invalid codec rows")
    expected={(1920,1080,8000000),(3840,2160,24000000),(3840,2160,16000000),(3840,2160,12000000)}
    groups={}
    for row in rows:
        require(row["mime"] in ("video/avc","video/hevc") and row["fps"]==30,"Invalid codec or cadence")
        shape=(row["width"],row["height"],row["bitrate"])
        require(shape in expected,"Unexpected codec case")
        group=groups.setdefault((row["codec"],row["mime"]),set())
        require(shape not in group,"Duplicate codec case");group.add(shape)
        require(row["trial"] in ("not_attempted","capability_error","failed","incomplete","encoded"),"Unknown trial result")
        if row["trial"]=="encoded":
            require(row["frames"]==12 and row["eos"] is True and row["eligible_like_wecut"] is True,
                    "Incomplete hardware encode evidence")
    require(all(g==expected for g in groups.values()),"Incomplete capability matrix")

def read_ready_report(raw):
    """ADB exec-out can return stderr text while the atomic JSON is not yet present."""
    raw=raw.lstrip("\ufeff \t\r\n")
    if not raw.startswith("{"):
        return None
    try:
        value=json.loads(raw)
    except json.JSONDecodeError as exc:
        # The app writes and renames atomically. A JSON-looking malformed result
        # is not ordinary file-not-found chatter; fail rather than accept it.
        raise ValueError("Invalid diagnostic JSON after report creation") from exc
    require(isinstance(value,dict),"Diagnostic result must be a JSON object")
    return value

def run_phone(adb,apk,package):
    require(re.fullmatch(re.escape(PREFIX)+r"[a-f0-9]{12}",package),"Refusing non-probe package")
    def a(*args,**kwargs):return run(adb,"-d",*args,**kwargs)
    require(a("get-state")=="device","Connect and unlock exactly one USB phone")
    model=a("shell","getprop","ro.product.model")
    sdk=int(a("shell","getprop","ro.build.version.sdk"))
    require(model and sdk>=29 and a("shell","getprop","ro.kernel.qemu") in ("","0"),"Real Android 10+ USB phone required")
    device={"model":model,"sdk":sdk,"abi":a("shell","getprop","ro.product.cpu.abi")}
    require(device["abi"]=="arm64-v8a","Expected ARM64 phone")
    require(not a("shell","pm","path",package,allow_failure=True),"Probe package already installed")
    installed=False
    try:
        result=a("install",str(apk),timeout=90)
        require("Success" in result,"Isolated probe installation failed")
        installed=True
        require(a("shell","pm","path",package).startswith("package:"),"Probe install identity unavailable")
        a("shell","am","start","-W","-n",package+"/"+ACTIVITY,timeout=60)
        begin=time.monotonic();next_message=begin
        while time.monotonic()-begin<240:
            raw=a("exec-out","run-as",package,"cat","files/codec-report.json",allow_failure=True)
            report=read_ready_report(raw)
            if report is not None:
                if report.get("status")=="error":
                    raise ValueError("Android codec diagnostic failed: "+str(report.get("error","unknown"))[:120])
                verify(report,device)
                report["device"]=device;report["release_approved"]=False
                return report
            if time.monotonic()>=next_message:
                print("Codec probe running:",int(time.monotonic()-begin),"seconds",flush=True)
                next_message=time.monotonic()+10
            time.sleep(2)
        raise ValueError("Codec probe timeout (240 seconds); no capability conclusion")
    finally:
        if installed:
            try:
                require("Success" in a("uninstall",package,timeout=90),"Probe removal failed")
            except Exception:
                print("Remove only this temporary probe after reconnecting:",package,flush=True)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--build-only",action="store_true",help="Compile, sign and verify without a phone")
    args=ap.parse_args()
    jar,bt,jbin,adb=sdk_tools()
    package=PREFIX+secrets.token_hex(6)
    with tempfile.TemporaryDirectory(prefix="wecut_codec_") as tmp:
        work=Path(tmp);apk=apk_build(work,package,jar,bt,jbin)
        if args.build_only:
            print("BUILD PASS. No APK published.",flush=True);return
        report=run_phone(adb,apk,package)
        path=Path.cwd()/("WE-CUT-CODEC-PROBE-"+time.strftime("%Y%m%d-%H%M%S")+".json")
        with path.open("x",encoding="utf-8") as f:json.dump(report,f,ensure_ascii=False,indent=2)
        for row in report["rows"]:
            if row["width"]==3840:print(row["mime"],row["codec"],row["bitrate"],row["trial"],
                 "size:",row.get("size_supported"),"rate:",row.get("size_rate_supported"),
                 "bitrate:",row.get("bitrate_supported"),flush=True)
        print("DIAGNOSTIC COMPLETE. Local report:",path,flush=True)
if __name__=="__main__":
    try:main()
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as exc:
        sys.exit("Codec probe incomplete: "+str(exc))
