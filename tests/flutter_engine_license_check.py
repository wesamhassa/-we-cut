import gzip
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from audit_flutter_engine_licenses import audit, REVISION, SOURCE, ARTIFACTS, NOTICE


class FlutterEngineEvidenceCheck(unittest.TestCase):
    def test_exact_source_and_notices(self):
        graph="\n".join("+--- io.flutter:"+a+":1.0.0-"+REVISION for a in sorted(ARTIFACTS))
        with tempfile.TemporaryDirectory() as tmp:
            apk=Path(tmp)/"fixture.apk"
            def write(raw):
                with zipfile.ZipFile(apk,"w") as z:
                    z.writestr(NOTICE,gzip.compress(raw))
            notice=SOURCE.read_bytes()+b"\nDart Authors\nSkia\n"
            write(notice)
            self.assertTrue(audit(graph,[apk])["packaged_notices"][0]["exact_engine_license_found"])
            with self.assertRaises(ValueError):
                audit(graph.replace(REVISION,"unknown"),[apk])
            write(b"Flutter Authors\nDart Authors\nSkia\n")
            with self.assertRaises(ValueError):
                audit(graph,[apk])
            write(notice)
            bad=Path(tmp)/"modified.LICENSE"
            bad.write_bytes(SOURCE.read_bytes()+b"changed")
            with self.assertRaises(ValueError):
                audit(graph,[apk],bad)


if __name__=="__main__":
    unittest.main()
