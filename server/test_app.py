import os
import sys
import unittest
from unittest.mock import patch, MagicMock
from pathlib import Path
from types import SimpleNamespace

os.environ["WECUT_TOKEN"] = "test-only-token-not-for-deployment-1234"
sys.modules["faster_whisper"] = MagicMock()
from fastapi.testclient import TestClient
import app

class ServerTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app.app)
        self.headers = {"Authorization": "Bearer " + os.environ["WECUT_TOKEN"]}

    def test_health(self):
        self.assertEqual(self.client.get("/health").status_code, 200)

    def test_unauthorized(self):
        with patch.object(app, "infer") as infer:
            self.assertEqual(self.client.post("/transcribe", content=b"audio").status_code, 401)
            self.assertEqual(self.client.post("/transcribe", content=b"audio", headers={"Authorization": "Bearer wrong"}).status_code, 401)
            infer.assert_not_called()

    def test_empty(self):
        self.assertEqual(self.client.post("/transcribe", content=b"", headers=self.headers).status_code, 400)

    def test_size_limit(self):
        with patch.object(app, "MAX_BYTES", 4), patch.object(app, "infer") as infer:
            self.assertEqual(self.client.post("/transcribe", content=b"12345", headers=self.headers).status_code, 413)
            infer.assert_not_called()

    def test_cleanup_and_result(self):
        paths = []
        def fake_infer(path):
            paths.append(path)
            self.assertEqual(Path(path).read_bytes(), b"audio")
            return {"text": "نص عربي", "segments": [{"start": 0, "end": 1, "text": "نص عربي"}], "language": "ar"}
        with patch.object(app, "infer", side_effect=fake_infer):
            result = self.client.post("/transcribe", content=b"audio", headers=self.headers)
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.json()["text"], "نص عربي")
        self.assertFalse(Path(paths[0]).exists())

    def test_cleanup_on_error(self):
        paths = []
        def fake_infer(path):
            paths.append(path)
            raise ValueError("private path")
        with patch.object(app, "infer", side_effect=fake_infer):
            result = self.client.post("/transcribe", content=b"audio", headers=self.headers)
        self.assertEqual(result.status_code, 422)
        self.assertNotIn("private path", result.text)
        self.assertFalse(Path(paths[0]).exists())

    def test_inference_segments(self):
        fake = MagicMock()
        fake.transcribe.return_value = (iter([SimpleNamespace(start=0.0, end=1.5, text=" سلام ")]), None)
        with patch.object(app, "model", fake):
            result = app.infer("fake.wav")
        self.assertEqual(result["segments"], [{"start": 0.0, "end": 1.5, "text": "سلام"}])
        self.assertEqual(fake.transcribe.call_args.kwargs["language"], "ar")
        self.assertTrue(fake.transcribe.call_args.kwargs["vad_filter"])


    def test_openai_missing_key(self):
        headers = dict(self.headers, **{"X-Transcription-Provider": "openai", "X-Audio-Extension": "wav"})
        with patch.dict(os.environ, {"OPENAI_API_KEY": ""}), patch.object(app.urllib.request, "urlopen") as call:
            result = self.client.post("/transcribe", content=b"audio", headers=headers)
            self.assertEqual(result.status_code, 503)
            call.assert_not_called()

    def test_openai_invalid_extension(self):
        headers = dict(self.headers, **{"X-Transcription-Provider": "openai", "X-Audio-Extension": "exe"})
        with patch.dict(os.environ, {"OPENAI_API_KEY": "test-only"}), patch.object(app.urllib.request, "urlopen") as call:
            result = self.client.post("/transcribe", content=b"audio", headers=headers)
            self.assertEqual(result.status_code, 415)
            call.assert_not_called()

    def test_openai_multipart_arabic(self):
        headers = dict(self.headers, **{"X-Transcription-Provider": "openai", "X-Audio-Extension": "wav"})
        with patch.dict(os.environ, {"OPENAI_API_KEY": "test-only"}), patch.object(app.urllib.request, "urlopen") as call, patch.object(app, "infer") as local:
            call.return_value.__enter__.return_value.read.return_value = '{"text":"نص عربي"}'.encode()
            result = self.client.post("/transcribe", content=b"audio", headers=headers)
            self.assertEqual(result.status_code, 200)
            self.assertEqual(result.json(), {"text": "نص عربي", "segments": [], "language": "ar"})
            request = call.call_args.args[0]
            self.assertEqual(request.full_url, "https://api.openai.com/v1/audio/transcriptions")
            self.assertEqual(request.get_header("Authorization"), "Bearer test-only")
            self.assertIn(b'name="model"\r\n\r\ngpt-transcribe\r\n', request.data)
            self.assertIn(b'name="languages[]"\r\n\r\nar\r\n', request.data)
            self.assertNotIn(b'name="language"', request.data)
            self.assertIn(b'filename="audio.wav"', request.data)
            local.assert_not_called()

if __name__ == "__main__":
    unittest.main()
