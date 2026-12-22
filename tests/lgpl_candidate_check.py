"""Check migration and binary-audit logic using synthetic ZIP fixtures."""
import contextlib
import io
import pathlib
import tempfile
import zipfile
import sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "scripts"))
from lgpl_candidate import migrate, audit

with tempfile.TemporaryDirectory() as tmp:
    root = pathlib.Path(tmp)
    (root / "pubspec.yaml").write_text("dependencies:\n  ffmpeg_kit_flutter_new: ^4.7.2\n")
    (root / "lib").mkdir()
    source = root / "lib" / "example.dart"
    source.write_text("import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';\nfinal codec = 'libx264';\n")
    with contextlib.redirect_stdout(io.StringIO()) as output:
        migrate(root)
    assert "ffmpeg_kit_flutter_new_full: 3.0.0" in (root / "pubspec.yaml").read_text()
    assert "package:ffmpeg_kit_flutter_new_full/" in source.read_text()
    assert "libx264" in source.read_text() and "Feature migration required" in output.getvalue()
    fixture = root / "fixture.zip"
    def write(payload, extra=None):
        with zipfile.ZipFile(fixture, "w") as z:
            z.writestr("lib/arm64-v8a/libavcodec.so", payload)
            if extra:
                z.writestr(extra, b"dummy")
    write(b"test configure --enable-libopenh264")
    audit(fixture)
    for payload, extra in [
        (b"--enable-libopenh264 --enable-gpl", None),
        (b"--enable-libopenh264 --enable-libx264", None),
        (b"no build configuration", None),
        (b"--enable-libopenh264", "lib/arm64-v8a/libx265.so"),
        (b"--enable-libopenh264", "lib/x86_64/libextra.so"),
    ]:
        write(payload, extra)
        try:
            audit(fixture)
        except SystemExit:
            pass
        else:
            raise AssertionError("Unsafe or unverifiable native configuration accepted")
print("Candidate migration and binary audit fixtures passed")
