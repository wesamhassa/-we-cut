#!/usr/bin/env python3
import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import audit_dependency_inventory as audit

class InventoryTests(unittest.TestCase):
    def test_inventory_and_review(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            pkg = root / "package"
            pkg.mkdir()
            (pkg / "LICENSE").write_text("example license", encoding="utf-8")
            config = root / "config.json"
            config.write_text(json.dumps({"packages": [{"name": "ffmpeg_kit_flutter_new", "rootUri": pkg.as_uri() + "/"}]}))
            deps = root / "deps.json"
            deps.write_text(json.dumps({"root": "we_cut", "packages": [{"name": "we_cut", "kind": "root"}, {
                "name": "ffmpeg_kit_flutter_new", "version": "4.7.2", "kind": "direct", "source": "hosted", "dependencies": []
            }]}))
            lock = root / "pubspec.lock"
            lock.write_text("lock content")
            graph = root / "gradle.txt"
            graph.write_text("+--- com.google.mediapipe:tasks-vision:0.10.26\n")
            model = root / "model.tflite"
            model.write_bytes(b"test model")
            apk = root / "fixture.zip"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("lib/arm64-v8a/libffmpeg.so", b"test native")
                archive.writestr("assets/irrelevant", b"no")
            args = SimpleNamespace(deps=deps, config=config, lock=lock, gradle=graph, model=model, apk=apk)
            one = audit.inventory(args)
            self.assertEqual(one, audit.inventory(args))
            self.assertEqual(one["dart"][0]["license_files"][0]["sha256"], audit.digest(b"example license"))
            self.assertEqual(len(one["native_libraries"]), 1)
            self.assertTrue(audit.review_errors({"status": "pending"}, one))
            review = dict(status="approved", distribution="gpl-compatible", inventory_sha256=one["inventory_sha256"])
            for key in ("reviewed_by", "license_evidence", "source_compliance", "asset_compliance", "security_review", "device_qa"):
                review[key] = "test evidence"
            self.assertEqual(audit.review_errors(review, one), [])
            review["distribution"] = "proprietary-reviewed"
            self.assertTrue(any("GPL FFmpeg" in e for e in audit.review_errors(review, one)))
            review["distribution"] = "gpl-compatible"
            lock.write_text("modified")
            two = audit.inventory(args)
            self.assertNotEqual(one["inventory_sha256"], two["inventory_sha256"])
            self.assertTrue(any("exact" in e for e in audit.review_errors(review, two)))

    def test_split_inventory(self):
        with tempfile.TemporaryDirectory() as d:
            paths=[]
            for abi in ("arm64-v8a","armeabi-v7a","x86_64"):
                path=Path(d)/f"{abi}.zip"
                with zipfile.ZipFile(path,"w") as z:
                    z.writestr(f"lib/{abi}/libtest.so",abi.encode())
                paths.append(path)
            rows=audit.native_inventory(paths)
            self.assertEqual(len(rows),3)
            self.assertEqual(rows,audit.native_inventory(list(reversed(paths))))
            with self.assertRaises(ValueError):
                audit.native_inventory(paths[:2])
            with self.assertRaises(ValueError):
                audit.native_inventory([paths[0],paths[0],paths[2]])

    def test_invalid_native_and_gradle(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "fixture.zip"
            with zipfile.ZipFile(p, "w") as archive:
                archive.writestr("lib/x86_64/libtest.so", b"fixture")
            with self.assertRaises(ValueError):
                audit.native_inventory(p)
        with self.assertRaises(ValueError):
            audit.graph_coordinates("+--- org.test:missing:1 FAILED")
        with self.assertRaises(ValueError):
            audit.graph_coordinates("empty")

if __name__ == "__main__":
    unittest.main()
