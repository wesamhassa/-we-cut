"""Verify persisted auth/share registration and isolated phone QA protection."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

NS='{http://schemas.android.com/apk/res/android}'
SCRIPT=Path(__file__).resolve().parents[1]/'scripts/harden_android_manifest.py'

class ManifestTest(unittest.TestCase):
    def test_production_and_isolated(self):
        for isolated in (False,True):
            with self.subTest(isolated=isolated),tempfile.TemporaryDirectory() as name:
                root=Path(name)
                p=root/'android/app/src/main/AndroidManifest.xml'
                p.parent.mkdir(parents=True)
                p.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application>'
                    '<activity android:name=".MainActivity" android:exported="true">'
                    '<intent-filter><action android:name="android.intent.action.MAIN"/>'
                    '<category android:name="android.intent.category.LAUNCHER"/></intent-filter>'
                    '</activity></application></manifest>')
                args=[sys.executable,str(SCRIPT)]+(['--isolated-qa'] if isolated else [])
                for _ in range(2):subprocess.run(args,cwd=root,check=True,capture_output=True)
                app=ET.parse(p).getroot().find('application');a=app.find('activity')
                self.assertEqual(app.get(NS+'allowBackup'),'false')
                self.assertEqual(app.get(NS+'usesCleartextTraffic'),'false')
                filters=a.findall('intent-filter')
                data=[x.attrib for f in filters for x in f.findall('data')]
                if isolated:
                    self.assertFalse(data)
                    self.assertEqual(len(filters),1)
                else:
                    self.assertEqual(len(filters),5)
                    self.assertIn({NS+'scheme':'com.wecut.app',NS+'host':'login-callback'},data)
                    self.assertEqual({x.get(NS+'mimeType') for x in data if NS+'mimeType' in x},{'audio/*','video/*','text/plain'})
                    meta=a.find('meta-data')
                    self.assertEqual(meta.get(NS+'name'),'flutter_deeplinking_enabled')
                    self.assertEqual(meta.get(NS+'value'),'false')

if __name__=='__main__':unittest.main()
