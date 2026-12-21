"""Regression checks for strict fixture diagnostics; no APK or Android required."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
from prepare_high_resolution_fixtures import validate_tracks


class FixtureTest(unittest.TestCase):
    def setUp(self):
        self.video = dict(width=3840,height=2160,codec_name="h264",pix_fmt="yuv420p",
            color_range="tv",color_space="bt709",color_transfer="bt709",color_primaries="bt709",
            avg_frame_rate="30/1",nb_frames="9000",duration="300.000000")
        self.audio = dict(codec_name="aac",sample_rate="48000",duration="300.000000")

    def validate(self):
        validate_tracks(self.video,self.audio,3840,2160,300,"fixture.mp4")

    def test_valid(self):
        self.validate()

    def test_reject_timestamp_drift(self):
        self.video.update(avg_frame_rate="900000/300001",duration="300.300000")
        with self.assertRaisesRegex(ValueError,r"video.avg_frame_rate:.*video.duration:"):
            self.validate()

    def test_reject_frame_loss_and_color_change(self):
        self.video.update(nb_frames="8999",color_space="bt2020nc")
        with self.assertRaisesRegex(ValueError,r"video.color_space:.*video.nb_frames:"):
            self.validate()

    def test_reject_audio_mismatch(self):
        self.audio.update(sample_rate="44100",duration="299.000000")
        with self.assertRaisesRegex(ValueError,r"audio.sample_rate:.*audio.duration:"):
            self.validate()

    def test_reject_missing_or_nonfinite_duration(self):
        for bad in (None,"nan","inf","N/A"):
            with self.subTest(bad=bad):
                self.audio["duration"]=bad
                with self.assertRaisesRegex(ValueError,r"audio.duration:"):
                    self.validate()


if __name__=="__main__":
    unittest.main()
