import sys
import tempfile
from pathlib import Path
from unittest.mock import patch
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import setup_windows_qa as s


class SetupCheck(unittest.TestCase):
    def test_versions(self):
        self.assertEqual(s.FLUTTER_VERSION, "3.50.3")
        self.assertIn("platforms;android-36", s.SDK_PACKAGES)
        self.assertIn("ndk;28.2.13676358", s.SDK_PACKAGES)
        self.assertEqual(len(s.CLI_SHA256), 64)

    def test_cli_staging(self):
        with tempfile.TemporaryDirectory() as t:
            sdk = Path(t) / "android"
            def fake_download(url, path, digest):
                with zipfile.ZipFile(path, "w") as archive:
                    archive.writestr("cmdline-tools/bin/sdkmanager.bat", "mock")
            with patch.object(s, "download", side_effect=fake_download) as dl:
                self.assertTrue(s.ensure_android_cli(sdk).is_file())
                self.assertTrue(s.ensure_android_cli(sdk).is_file())
                dl.assert_called_once()
            self.assertFalse(list(sdk.glob("wecut-sdk-*")))

    def test_existing_incomplete_cli_untouched(self):
        with tempfile.TemporaryDirectory() as t:
            sdk = Path(t)
            old = sdk / "cmdline-tools" / "latest" / "keep"
            old.parent.mkdir(parents=True)
            old.write_text("existing")
            with self.assertRaises(RuntimeError):
                s.ensure_android_cli(sdk)
            self.assertEqual(old.read_text(), "existing")

    def test_hash_mismatch(self):
        import io
        with tempfile.TemporaryDirectory() as t:
            with patch.object(s.urllib.request, "urlopen", return_value=io.BytesIO(b"wrong")):
                with self.assertRaisesRegex(RuntimeError, "SHA-256 mismatch"):
                    s.download(s.CLI_URL, Path(t) / "cli.zip", s.CLI_SHA256)

    def test_existing_flutter_version(self):
        with tempfile.TemporaryDirectory() as t:
            base = Path(t)
            launcher = base / "flutter" / "bin" / "flutter.bat"
            launcher.parent.mkdir(parents=True)
            launcher.write_text("mock")
            with patch.object(s.subprocess, "check_output", return_value="3.50.3\n"):
                self.assertEqual(s.ensure_flutter(base, "git"), launcher)
            with patch.object(s.subprocess, "check_output", return_value="3.50.4\n"):
                with self.assertRaises(RuntimeError):
                    s.ensure_flutter(base, "git")


if __name__ == "__main__":
    unittest.main()
