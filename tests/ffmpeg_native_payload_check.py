import json
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from audit_ffmpeg_native_payload import prepare,audit,CORE,PREFIX

COORD="com.antonkarpenko:ffmpeg-kit-full:2.3.0"

class NativePayloadTest(unittest.TestCase):
    def test_notice_and_native_provenance(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            folder=root/"com.antonkarpenko/ffmpeg-kit-full/2.3.0/hash"
            folder.mkdir(parents=True)
            aar=folder/"fixture.aar"
            def make_aar(extra=None):
                with zipfile.ZipFile(aar,"w") as z:
                    for name in sorted(CORE):z.writestr("jni/arm64-v8a/"+name,name)
                    z.writestr("LICENSES/NOTICE.txt","FFmpeg OpenH264 upstream notice")
                    z.writestr("LICENSES/third-party/openh264/LICENSE","fixture BSD")
                    if extra:z.writestr(extra,"bad")
            make_aar()
            prepared=root/"assets"
            manifest=prepare(root,COORD,prepared)
            self.assertEqual(len(manifest["entries"]),2)
            with self.assertRaises(ValueError):prepare(root,COORD,prepared)
            apk=root/"fixture.apk"
            def make_apk(*,altered=False,omit=False,with_notices=True,tamper=False):
                with zipfile.ZipFile(apk,"w") as z:
                    for name in sorted(CORE):
                        if omit and name=="libavcodec.so":continue
                        z.writestr("lib/arm64-v8a/"+name,b"changed" if altered and name=="libavcodec.so" else name)
                    if with_notices:
                        for p in prepared.rglob("*"):
                            if p.is_file():
                                rel=p.relative_to(prepared).as_posix()
                                z.writestr(PREFIX+rel,b"wrong" if tamper and rel.endswith("NOTICE.txt") else p.read_bytes())
            make_apk()
            result=audit(root,COORD,apk,True)
            self.assertEqual(result["identical_native"],len(CORE))
            self.assertEqual(result["verified_packaged_notice_entries"],2)
            make_apk(altered=True)
            self.assertEqual(audit(root,COORD,apk,True)["different_native"],1)
            make_apk(omit=True)
            with self.assertRaises(ValueError):audit(root,COORD,apk,True)
            make_apk(with_notices=False)
            with self.assertRaises(ValueError):audit(root,COORD,apk,True)
            self.assertEqual(audit(root,COORD,apk,False)["verified_packaged_notice_entries"],0)
            make_apk(tamper=True)
            with self.assertRaises(ValueError):audit(root,COORD,apk,True)
            make_aar("LICENSES/../escape")
            with self.assertRaises(ValueError):prepare(root,COORD,root/"other")

if __name__=="__main__":unittest.main()
