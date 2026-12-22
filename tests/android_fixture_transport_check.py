#!/usr/bin/env python3
"""Exercise binary fixture transfer and fail-closed hash checks with a fake adb."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[1]
FAKE=r'''#!/usr/bin/env python3
import os, re, shutil, sys
from pathlib import Path
root=Path(os.environ["MOCK_ANDROID"])
args=sys.argv[1:]
prefix=["shell","run-as","com.wecut.we_cut"]
if args[:2]==["shell","getprop"]:
    print(os.environ.get("QA_EMULATOR","1"))
elif args[:3]==prefix:
    if args[3:5]==["rm","-rf"]:
        shutil.rmtree(root/args[5],ignore_errors=True)
    elif args[3:5]==["mkdir","-p"]:
        (root/args[5]).mkdir(parents=True,exist_ok=True)
    else:sys.exit(3)
elif args[:2]==["shell","-T"]:
    match=re.fullmatch(r"run-as com\.wecut\.we_cut sh -c 'cat > (app_flutter/WE_CUT/qa-input/source_(?:1080|2160)\.mp4)'",args[2])
    if not match:sys.exit(4)
    data=sys.stdin.buffer.read()
    if os.environ.get("CORRUPT")=="1":data+=b"bad"
    (root/match[1]).write_bytes(data)
elif args[:4]==["exec-out","run-as","com.wecut.we_cut","cat"]:
    sys.stdout.buffer.write((root/args[4]).read_bytes())
else:sys.exit(5)
'''
with tempfile.TemporaryDirectory() as tmp:
    d=Path(tmp)
    mock=d/"adb";mock.write_text(FAKE);mock.chmod(0o755)
    fixtures=d/"fixtures";fixtures.mkdir()
    android=d/"android";android.mkdir()
    records=[]
    for h in (1080,2160):
        data=bytes(range(256))*h
        (fixtures/f"source_{h}.mp4").write_bytes(data)
        records.append({"height":h,"sha256":hashlib.sha256(data).hexdigest()})
    (fixtures/"manifest.json").write_text(json.dumps({"recipe":3,"fixtures":records}))
    env={**os.environ,"PATH":f"{d}:{os.environ['PATH']}","MOCK_ANDROID":str(android)}
    cmd=["bash",str(ROOT/"scripts/push_android_qa_fixtures.sh"),str(fixtures)]
    refused=subprocess.run(cmd,env={**env,"QA_EMULATOR":"0"},capture_output=True,text=True)
    assert refused.returncode==2 and not list(android.iterdir()),"Modified a physical phone"
    valid=subprocess.run(cmd,env=env,capture_output=True,text=True)
    assert valid.returncode==0,valid.stderr
    for h in (1080,2160):
        assert (android/f"app_flutter/WE_CUT/qa-input/source_{h}.mp4").read_bytes()==(fixtures/f"source_{h}.mp4").read_bytes()
    corrupted=subprocess.run(cmd,env={**env,"CORRUPT":"1"},capture_output=True,text=True)
    assert corrupted.returncode!=0,"Corrupted Android transfer accepted"
    (fixtures/"source_1080.mp4").write_bytes(b"corrupt host")
    corrupted=subprocess.run(cmd,env=env,capture_output=True,text=True)
    assert corrupted.returncode!=0,"Corrupted host fixture accepted"
print("Fixture transport gate: exact binary transfer accepted; both corruptions rejected.")
