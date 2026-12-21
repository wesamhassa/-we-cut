import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from audit_android_licenses import evidence, resolved_coordinates

class EvidenceTests(unittest.TestCase):
    def test_selected_coordinates(self):
        graph="+--- org.example:lib:1 -> 2 (*)\n+--- org.other:thing:1 -> org.example:other:3\n"
        self.assertEqual(resolved_coordinates(graph),["org.example:lib:2","org.example:other:3"])
        with self.assertRaises(ValueError):
            resolved_coordinates("+--- a:b:3 FAILED")
    def test_candidate_exact_archive_and_notices(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t)
            coord="com.antonkarpenko:ffmpeg-kit-full:2.3.0"
            folder=root/"com.antonkarpenko"/"ffmpeg-kit-full"/"2.3.0"/"hash"
            folder.mkdir(parents=True)
            pom=folder/"ffmpeg-kit-full-2.3.0.pom"
            pom.write_text('<project xmlns="http://maven.apache.org/POM/4.0.0"><licenses><license><name>LGPL</name><url>https://example.org/license</url></license></licenses></project>')
            aar=folder/"ffmpeg-kit-full-2.3.0.aar"
            def write(notice):
                with zipfile.ZipFile(aar,"w") as z:
                    z.writestr("jni/arm64-v8a/libavcodec.so",b"fixture")
                    if notice:z.writestr("LICENSES/NOTICE.txt","OpenH264 source BSD")
            write(True)
            report=evidence("+--- "+coord,root,coord,True)
            self.assertEqual(report["declared_pom_licenses"],1)
            self.assertTrue(report["ffmpeg_artifacts"][0]["archives"][0]["notice_present"])
            self.assertEqual(report,evidence("+--- "+coord,root,coord,True))
            write(False)
            with self.assertRaises(ValueError):evidence("+--- "+coord,root,coord,True)
            with self.assertRaises(ValueError):evidence("+--- "+coord,root,coord+"1")
if __name__=="__main__":
    unittest.main()
