import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from package_size_experiment import compare, verify_packaging
from configure_compact_packaging import configure


class PackageExperimentCheck(unittest.TestCase):
    def test_gradle_multiple_android_blocks(self):
        source='android {\n    defaultConfig { minSdk = 24 }\n}\nandroid {\n    androidResources { noCompress += "tflite" }\n}\n'
        updated=configure(source)
        self.assertTrue(updated.startswith(source.rstrip()))
        self.assertEqual(updated.count("useLegacyPackaging = true"),1)
        with self.assertRaises(ValueError):
            configure(updated)
        with self.assertRaises(ValueError):
            configure("plugins {}")
    def test_comparison_and_payload_rejection(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "standard.apk", Path(tmp) / "compact.apk"

            def make(path, compressed=False, lib=b"A" * 100000, asset=b"model", abi="arm64-v8a"):
                with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED if compressed else zipfile.ZIP_STORED) as z:
                    z.writestr(f"lib/{abi}/libavcodec.so", lib)
                    z.writestr("assets/model.tflite", asset)
                    z.writestr("classes.dex", b"code")
                    z.writestr("AndroidManifest.xml", b"extract" if compressed else b"direct")

            make(a)
            make(b, compressed=True)
            result = compare(a, b)
            self.assertEqual(verify_packaging(b, "arm64-v8a", True)["native_libraries"], 1)
            with self.assertRaises(ValueError):
                verify_packaging(b, "arm64-v8a", False)
            self.assertEqual(result["identical_native_libraries"], 1)
            self.assertEqual(result["identical_payload_entries"], 3)
            self.assertGreater(result["download_savings_bytes"], 0)
            self.assertEqual(result["extracted_native_bytes"], 100000)
            for args in (dict(lib=b"B" * 100000), dict(asset=b"wrong"), dict(abi="x86_64")):
                make(b, compressed=True, **args)
                with self.assertRaises(ValueError):
                    compare(a, b)
            make(b)
            with self.assertRaises(ValueError):
                compare(a, b)


if __name__ == "__main__":
    unittest.main()
