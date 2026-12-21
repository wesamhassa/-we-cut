import json
import pathlib
import sys
import tempfile
import zipfile
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]/"scripts"))
from audit_fonts import inventory, git_blob

with tempfile.TemporaryDirectory() as directory:
    root=pathlib.Path(directory)
    (root/"docs").mkdir()
    (root/"assets/fonts").mkdir(parents=True)
    (root/"lib").mkdir()
    files=[]
    for name in ("Cairo-Variable.ttf","Amiri-Regular.ttf","Amiri-Bold.ttf","OFL-Cairo.txt","OFL-Amiri.txt"):
        relative="assets/fonts/"+name
        data=b"\x00\x01\x00\x00fixture" if name.endswith(".ttf") else b"SIL OPEN FONT LICENSE fixture"
        (root/relative).write_bytes(data)
        files.append(dict(path=relative,source="https://example.test/font",git_blob_sha1=git_blob(data),license="OFL-1.1"))
    manifest=root/"docs/font_provenance.json"
    manifest.write_text(json.dumps(dict(schema=1,files=files)))
    package=root/"fixture.zip"
    with zipfile.ZipFile(package,"w") as z:
        for item in files:
            z.write(root/item["path"],"assets/flutter_assets/"+item["path"])
    assert len(inventory(manifest,[package]))==5
    asset=root/files[0]["path"]
    original=asset.read_bytes()
    asset.write_bytes(original+b"changed")
    try:
        inventory(manifest,[package])
    except ValueError: pass
    else: raise AssertionError("Source asset mismatch accepted")
    asset.write_bytes(original)
    with zipfile.ZipFile(package,"w") as z:
        for i,item in enumerate(files):
            z.writestr("assets/flutter_assets/"+item["path"],b"altered" if i==0 else (root/item["path"]).read_bytes())
    try:
        inventory(manifest,[package])
    except ValueError: pass
    else: raise AssertionError("APK asset mismatch accepted")
    (root/"lib/online.dart").write_text("import 'package:google_fonts/google_fonts.dart';")
    try:
        inventory(manifest)
    except ValueError: pass
    else: raise AssertionError("Runtime font package import accepted")
print("Font audit fixtures passed")
