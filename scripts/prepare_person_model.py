#!/usr/bin/env python3
"""Prepare generated Android Gradle project and verified MediaPipe asset."""
import hashlib
import pathlib
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
MODEL = ROOT / "android/app/src/main/assets/wecut_selfie_segmenter.tflite"
SHA = "191ac9529ae506ee0beefa6b2c945a172dab9d07d1e802a290a4e4038226658b"
URLS = (
    "https://huggingface.co/litert-community/MediaPipe-ImageSegmenter-Selfie-Square/resolve/main/selfie_segmenter.tflite",
    "https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_segmenter/float16/latest/selfie_segmenter.tflite",
)
SIZE = 249537
def verified(data):
    return len(data) == SIZE and hashlib.sha256(data).hexdigest() == SHA

MODEL.parent.mkdir(parents=True, exist_ok=True)
if not MODEL.exists() or not verified(MODEL.read_bytes()):
    errors = []
    for url in URLS:
        try:
            with urllib.request.urlopen(url, timeout=60) as response:
                data = response.read(SIZE+1)
            if not verified(data):
                raise ValueError("SHA-256 or size mismatch")
            tmp = MODEL.with_suffix(".tmp")
            tmp.write_bytes(data)
            tmp.replace(MODEL)
            break
        except Exception as e:
            errors.append(str(e))
    else:
        raise SystemExit("Could not verify the official selfie model: " + "; ".join(errors))
assert verified(MODEL.read_bytes())
print("MediaPipe selfie model verified with SHA-256:", SHA)

gradle = ROOT / "android/app/build.gradle.kts"
text = gradle.read_text()
marker = "// WE CUT verified MediaPipe integration"
if marker not in text:
    text += '''
// WE CUT verified MediaPipe integration
android {
    androidResources {
        noCompress += "tflite"
    }
}
dependencies {
    implementation("com.google.mediapipe:tasks-vision:0.10.26")
}
'''
    gradle.write_text(text)

marker = "// WE CUT hybrid export"
text = gradle.read_text()
if marker not in text:
    text += '''
// WE CUT hybrid export
dependencies {
    implementation("androidx.media3:media3-transformer:1.9.2")
}
'''
    gradle.write_text(text)
