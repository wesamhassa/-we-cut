#!/usr/bin/env python3
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from audit_split_packages import report,ABIS
from audit_android_apk import run
class SplitTests(unittest.TestCase):
    def test_split_size_and_architecture(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)
            for abi in ABIS:
                with zipfile.ZipFile(root/f"app-{abi}-release.apk","w") as z:
                    z.writestr(f"lib/{abi}/libfixture.so",b"fixture")
            self.assertEqual(set(report(root,10000)),set(ABIS))
            with self.assertRaises(ValueError): report(root,10)
            with self.assertRaises(SystemExit): run(root/"app-armeabi-v7a-release.apk",False,"arm64-v8a")
            with zipfile.ZipFile(root/"app-arm64-v8a-release.apk","a") as z:
                z.writestr("lib/x86_64/libwrong.so",b"wrong architecture")
            with self.assertRaises(ValueError): report(root,10000)
if __name__=="__main__":unittest.main()
