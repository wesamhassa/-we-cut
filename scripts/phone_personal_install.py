#!/usr/bin/env python3
"""Windows/ADB owner-only backup and install. Nothing is uninstalled by --backup."""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import tarfile
from pathlib import Path

ORIGINAL = "com.wecut.we_cut"
TESTS = ("com.wecut.we_cut.test", "com.wecut.we_cut.qac1594fdffb24")
CERT = "2e51204497ade7e7c61221464e3746ab67edc1c3eade58da31477a31a585921c"
SDK = Path.home() / "WE-CUT-SDK" / "android"

def digest(p):
    with p.open("rb") as f: return hashlib.file_digest(f, "sha256").hexdigest()

def executable(*options):
    for x in options:
        if x and Path(x).is_file(): return str(x)
    raise RuntimeError("ADB / Android SDK tool missing")

def adb_path():
    return executable(SDK/"platform-tools"/"adb.exe",Path.home()/"ADB"/"platform-tools"/"adb.exe",shutil.which("adb"))

def run(adb,*args,check=True):
    p=subprocess.run([adb,"-d",*args],capture_output=True,text=True,encoding="utf-8",errors="replace")
    if check and p.returncode: raise RuntimeError(f"ADB {' '.join(args[:3])}: {p.stderr.strip() or p.stdout.strip()}")
    return p

def packages(adb):
    p=run(adb,"shell","pm","list","packages","-3")
    return {line.strip().removeprefix("package:") for line in p.stdout.splitlines() if line.startswith("package:")}

def installed_paths(adb,pkg):
    p=run(adb,"shell","pm","path",pkg)
    paths=[x.strip().removeprefix("package:") for x in p.stdout.splitlines() if x.startswith("package:")]
    if not paths or any(not re.fullmatch(r"/data/app/[^\r\n]+\.apk",x) for x in paths):
        raise RuntimeError(f"Unexpected APK paths for {pkg}")
    return paths

def verify_tar(path):
    with tarfile.open(path,"r:") as t:
        members=t.getmembers()
        if not members: raise RuntimeError("Empty backup archive")
        if any(m.name.startswith("/") or ".." in Path(m.name).parts for m in members):
            raise RuntimeError("Unexpected path in backup archive")
    with path.open("rb") as f:
        f.seek(-1024,2)
        if f.read(1024)!=b"\0"*1024:
            raise RuntimeError("Archive lacks valid tar end markers")
    return len(members)

def row(root,path):
    return {"path":path.relative_to(root).as_posix(),"bytes":path.stat().st_size,"sha256":digest(path)}

def backup(adb):
    present=packages(adb)
    targets=[p for p in TESTS if p in present]
    if not targets: raise RuntimeError("No recognized WE CUT test packages found")
    root=Path.home()/"WE-CUT-Backups"/datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    root.mkdir(parents=True,exist_ok=False)
    manifest={"schema":1,"packages":[],"complete":False}
    print(f"Backup folder: {root}",flush=True)
    for pkg in targets:
        folder=root/pkg
        folder.mkdir()
        print(f"Backing up {pkg} (no uninstall)...",flush=True)
        run(adb,"shell","am","force-stop",pkg)
        record={"package":pkg,"files":[],"data_backup_complete":False}
        manifest["packages"].append(record)
        for i,remote in enumerate(installed_paths(adb,pkg)):
            dest=folder/f"installed-{i}-{Path(remote).name}"
            run(adb,"pull",remote,str(dest));record["files"].append(row(root,dest))
        size=run(adb,"shell","run-as",pkg,"du","-sk",".",check=False)
        m=re.match(r"\s*(\d+)\s",size.stdout)
        if size.returncode or not m:
            print(f"Cannot access app-private data using run-as for {pkg}; no deletion authorized. {size.stderr.strip()}",flush=True)
            continue
        estimate=int(m.group(1))*1024
        if shutil.disk_usage(root).free < estimate+200*1024*1024:
            print("Not enough free disk for a verified backup. No deletion authorized.",flush=True)
            continue
        tar=folder/"app-private.tar"
        with tar.open("wb") as f:
            p=subprocess.run([adb,"-d","exec-out","run-as",pkg,"tar","-cf","-","."],stdout=f,stderr=subprocess.PIPE)
        if p.returncode:
            print(f"Private backup failed for {pkg}. No deletion authorized: {p.stderr.decode(errors='replace')[:300]}",flush=True)
            continue
        count=verify_tar(tar)
        record["files"].append(row(root,tar))
        record["private_entries"]=count
        external_ok=True
        for sub in ("Android/data","Android/media"):
            remote=f"/sdcard/{sub}/{pkg}"
            status=run(adb,"shell","ls","-d",remote,check=False)
            if status.returncode:
                msg=status.stderr+" "+status.stdout
                if "No such file" not in msg:
                    print(f"Cannot confirm external folder {remote}; deletion blocked.",flush=True)
                    external_ok=False
                continue
            destination=folder/("external-"+sub.rsplit("/",1)[-1])
            p=run(adb,"pull",remote,str(destination),check=False)
            if p.returncode:
                print(f"External folder copy failed for {remote}: {p.stderr.strip()}",flush=True)
                external_ok=False;continue
            for f in sorted(destination.rglob("*")):
                if f.is_file():record["files"].append(row(root,f))
        record["data_backup_complete"]=external_ok
        print(f"BACKUP {'PASS' if external_ok else 'INCOMPLETE'} {pkg}: {count} private tar entries",flush=True)
    manifest["complete"]=all(x["data_backup_complete"] for x in manifest["packages"])
    path=root/"backup-manifest.json"
    path.write_text(json.dumps(manifest,indent=2),encoding="utf-8")
    print(f"{'BACKUP PASS' if manifest['complete'] else 'BACKUP INCOMPLETE'}: {path}",flush=True)
    if not manifest["complete"]: raise RuntimeError("Backup incomplete. Nothing was uninstalled.")

def verify_receipt(path):
    root=path.parent.resolve()
    m=json.loads(path.read_text())
    if not m.get("complete") or not m.get("packages"):
        raise RuntimeError("Backup incomplete")
    for record in m["packages"]:
        if record["package"] not in TESTS or record.get("data_backup_complete") is not True or not record.get("files"):
            raise RuntimeError("Unexpected or incomplete backup record")
        if not any(x["path"].endswith("/app-private.tar") for x in record["files"]):
            raise RuntimeError("Missing app-private tar backup")
        for f in record["files"]:
            p=(root/f["path"]).resolve()
            if not p.is_relative_to(root) or not p.is_file() or p.stat().st_size!=f["bytes"] or digest(p)!=f["sha256"]:
                raise RuntimeError("Backup file mismatch: "+str(p))
    return m

def sdk_tool(name):
    candidates=list((SDK/"build-tools").glob("*/"+name))
    if not candidates:raise RuntimeError("Missing Android SDK tool "+name)
    def version(p):return tuple(map(int,re.findall(r"\d+",p.parent.name)))
    return str(max(candidates,key=version))

def apk_identity(apk,expected_sha):
    if not re.fullmatch(r"[a-fA-F0-9]{64}", expected_sha) or digest(apk)!=expected_sha.lower():
        raise RuntimeError("APK SHA-256 mismatch")
    platform="windows" if os.name=="nt" else "linux"
    signer=sdk_tool("apksigner.bat" if platform=="windows" else "apksigner")
    aapt=sdk_tool("aapt.exe" if platform=="windows" else "aapt")
    p=subprocess.run([signer,"verify","--print-certs",str(apk)],capture_output=True,text=True,check=True)
    fingerprints=set(re.findall(r"(?:Signer #[1-9]\d* certificate|V\d+(?:[.-]\d+)? Signer(?: #[1-9]\d*)?: certificate) SHA-256 digest:\s*([a-fA-F0-9]{64})",p.stdout))
    if {x.lower() for x in fingerprints}!={CERT}:raise RuntimeError("APK signing certificate mismatch")
    p=subprocess.run([aapt,"dump","badging",str(apk)],capture_output=True,text=True,check=True)
    if not re.search(r"package: name='com\.wecut\.we_cut' versionCode='2203' versionName='3\.0\.0'",p.stdout):
        raise RuntimeError("Wrong application package/version")
    print("APK IDENTITY AND SIGNATURE PASS",flush=True)

def install(adb,apk,sha,receipt,cleanup):
    m=verify_receipt(receipt) if cleanup else None
    apk_identity(apk,sha)
    present=packages(adb)
    # Existing original must be updated in place. Do not uninstall it on mismatch.
    p=run(adb,"install","-r",str(apk))
    if "Success" not in p.stdout:raise RuntimeError("Install not confirmed: "+p.stdout)
    dump=run(adb,"shell","dumpsys","package",ORIGINAL).stdout
    if ORIGINAL not in packages(adb) or not re.search(r"\bversionCode=2203\b",dump):
        raise RuntimeError("Installed original identity/version not confirmed; no test package removed")
    print("INSTALL PASS: com.wecut.we_cut versionCode=2203",flush=True)
    if cleanup:
        for r in m["packages"]:
            pkg=r["package"]
            if pkg in packages(adb):
                # Compare backup APKs to the currently installed test APKs.
                remote=installed_paths(adb,pkg)
                local=[f for f in r["files"] if re.search(r"/installed-\d+-[^/]+\.apk$",f["path"])]
                if len(remote)!=len(local):raise RuntimeError("Test APK splits changed since backup; re-backup required")
                for index,rpath in enumerate(remote):
                    h=run(adb,"shell","sha256sum",rpath).stdout.split()[0]
                    match=[f for f in local if f["path"].split("/")[-1].startswith(f"installed-{index}-")]
                    if len(match)!=1 or match[0]["sha256"]!=h:raise RuntimeError("Test APK changed since backup; re-backup required")
                print(f"Removing backed-up test package {pkg}...",flush=True)
                p=run(adb,"uninstall",pkg)
                if "Success" not in p.stdout or pkg in packages(adb):
                    raise RuntimeError(f"Uninstall not confirmed for {pkg}")
        print("CLEANUP PASS. The original package was never uninstalled.",flush=True)

def main():
    p=argparse.ArgumentParser()
    g=p.add_mutually_exclusive_group(required=True);g.add_argument("--backup",action="store_true");g.add_argument("--install",type=Path)
    p.add_argument("--sha256");p.add_argument("--receipt",type=Path);p.add_argument("--cleanup-tests",action="store_true")
    args=p.parse_args()
    adb=adb_path()
    run(adb,"get-state")
    if args.backup:backup(adb)
    else:
        if not args.sha256 or (args.cleanup_tests and not args.receipt):p.error("provide --sha256 and backup --receipt if cleanup requested")
        install(adb,args.install.resolve(),args.sha256,args.receipt,args.cleanup_tests)
if __name__=="__main__":
    try:main()
    except Exception as e:raise SystemExit("INCOMPLETE: "+str(e))
