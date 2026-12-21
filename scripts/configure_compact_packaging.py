#!/usr/bin/env python3
"""Configure native compression only in a generated, isolated Gradle project."""
import argparse
import re
from pathlib import Path

MARKER = "// WE CUT CI-only compact package experiment"
BLOCK = """
// WE CUT CI-only compact package experiment
android {
    packagingOptions {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}
"""


def configure(text):
    if MARKER in text or re.search(r"\buseLegacyPackaging\b", text):
        raise ValueError("Existing native packaging policy; review rather than overwrite")
    if not re.search(r"(?m)^android\s*\{", text):
        raise ValueError("Generated Android Gradle configuration not found")
    # The generated project contains multiple android blocks (including the
    # MediaPipe resource rule). Gradle merges these DSL blocks; append one
    # independent block instead of assuming there is just one.
    return text.rstrip() + "\n" + BLOCK


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("gradle", type=Path)
    args = parser.parse_args()
    args.gradle.write_text(configure(args.gradle.read_text()))
    print("Configured isolated compact APK experiment.")
