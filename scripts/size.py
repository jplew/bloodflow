#!/usr/bin/env python3
"""Profile a local macOS bundle and a ZIP made from exactly its files."""
from pathlib import Path
from zipfile import ZipFile
import argparse
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", type=Path, nargs="?", default=Path(".build/v3/Bloodflow.app"))
args = parser.parse_args()
app = args.app.resolve(strict=True)
resources = app / "Contents/Resources"
speech, = resources.glob("*.tzf")
groups = {
    "tinyasr speech model": [speech],
    "Voice detection": [resources / "silero_vad.onnx"],
    "Paragraph formatting": [resources / "tinypar.tpar"],
    "App executable incl. inference": [app / "Contents/MacOS/Bloodflow"],
}
files = {p for p in app.rglob("*") if p.is_file()}
groups["Other bundle files"] = sorted(files.difference(*groups.values()))

with tempfile.TemporaryDirectory() as folder:
    archive = Path(folder) / "Bloodflow.zip"
    subprocess.run(["ditto", "-c", "-k", "--keepParent", str(app), str(archive)], check=True)
    with ZipFile(archive) as zipped:
        assert zipped.testzip() is None
        total = sum(p.stat().st_size for p in files)
        print(f'{"Component":<34} {"Bundle B":>12} {"ZIP B":>12} {"Share":>8}')
        for name, paths in groups.items():
            size = sum(p.stat().st_size for p in paths)
            compressed = sum(zipped.getinfo(p.relative_to(app.parent).as_posix()).compress_size for p in paths)
            print(f"{name:<34} {size:>12,} {compressed:>12,} {size / total:>8.1%}")
        print(f'{"Total incl. ZIP metadata":<34} {total:>12,} {archive.stat().st_size:>12,} {1:>8.1%}')
