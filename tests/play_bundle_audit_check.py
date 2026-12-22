import hashlib
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from audit_play_bundle import native_rows, verify_manifest

class AuditTest(unittest.TestCase):
    def test_native_bundle_and_apk_rows_equal(self):
        with tempfile.TemporaryDirectory() as d:
            a, b = (Path(d)/n for n in ("a.aab","b.apk"))
            for path,prefix in ((a,"base/"),(b,"")):
                with zipfile.ZipFile(path,"w") as z:
                    for abi in ("arm64-v8a","armeabi-v7a","x86_64"):
                        z.writestr(prefix+"lib/"+abi+"/libapp.so",abi.encode())
            one=native_rows(a,"base/")
            self.assertEqual(one,native_rows(b))
            self.assertEqual(one["lib/arm64-v8a/libapp.so"]["sha256"],hashlib.sha256(b"arm64-v8a").hexdigest())
            with zipfile.ZipFile(b,"w") as z:
                z.writestr("lib/arm64-v8a/libapp.so",b"arm64-v8a")
            with self.assertRaises(ValueError):
                native_rows(b)

    def test_manifest_blocks_external_install_and_old_api(self):
        xml='<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.wecut.we_cut" android:versionCode="4204" android:versionName="3.0.0"><uses-sdk android:targetSdkVersion="36"/><application android:allowBackup="false" android:usesCleartextTraffic="false"/></manifest>'
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"AndroidManifest.xml"
            p.write_text(xml)
            verify_manifest(p)
            p.write_text(xml.replace('targetSdkVersion="36"','targetSdkVersion="35"'))
            with self.assertRaises(AssertionError):
                verify_manifest(p)
            p.write_text(xml.replace('<uses-sdk','<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/><uses-sdk'))
            with self.assertRaises(AssertionError):
                verify_manifest(p)

if __name__=="__main__":
    unittest.main()
