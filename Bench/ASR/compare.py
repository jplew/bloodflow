# /// script
# dependencies = ["duckdb==1.4.3"]
# ///
"""Run from the repository root after ./build.sh, using uv run Bench/ASR/compare.py."""
import argparse
import os
import plistlib
import time
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

import duckdb

parser = argparse.ArgumentParser(description=__doc__)
packs = [Path(line.split()[1]) for line in Path("scripts/models.files").read_text().splitlines()]
parser.add_argument("--pack", choices=[p.stem.removesuffix(".tzf") for p in packs])
parser.add_argument("--limit", type=int, default=73, choices=range(1, 74), metavar="1-73")
args = parser.parse_args()
renderer = "native"
work = Path(".build") / f"asr-{renderer}-{args.pack or 'all'}-{args.limit}"
work.mkdir(parents=True, exist_ok=True)
dataset = work / "clean.parquet"
if not dataset.exists():
    subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", dataset,
                    "https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy/"
                    "resolve/5be91486e11a2d616f4ec5db8d3fd248585ac07a/clean/validation-00000-of-00001.parquet"], check=True)
if hashlib.sha256(dataset.read_bytes()).hexdigest() != "4e69a06fa5edc90921e5e7e39a7084881f8b3ed9c805c574f4f39c6fde27c603":
    sys.exit("unexpected dataset")
rows = duckdb.sql("SELECT id, text, audio.bytes FROM read_parquet(?) ORDER BY id", params=[str(dataset)]).fetchall()[:args.limit]
clips = []
for uid, _, audio in rows:
    path = work / (uid + ".flac")
    path.write_bytes(audio)
    clips.append(path)

def words(text):
    return re.findall("[a-z0-9]+", text.lower().replace("’", "").replace("'", ""))

def distance(a, b):
    costs = list(range(len(b) + 1))
    for i, x in enumerate(a):
        prev, costs = costs, [i + 1]
        for j, y in enumerate(b):
            costs.append(min(prev[j+1]+1, costs[j]+1, prev[j]+(x != y)))
    return costs[-1]

# Use the signed executable and exercise its real offline file path.
app = Path(".build/v3/Bloodflow.app/Contents")
original = plistlib.loads((app / "Info.plist").read_bytes())["BloodflowSpeechModel"]
current = original

def build(code):
    subprocess.run(["./build.sh"], env=dict(os.environ, BLOODFLOW_MODEL=code), check=True)

try:
    for name in packs:
        code = name.stem.removesuffix(".tzf")
        if args.pack and args.pack != code:
            continue
        if current != code:
            current = code
            build(code)
        errors = count = 0
        start = time.monotonic()
        with (work / f"{code}.jsonl").open("w") as log:
            for (uid, ref, _), clip in zip(rows, clips):
                result = subprocess.check_output([app / "MacOS/Bloodflow", "--transcribe", clip], text=True)
                _, mark, text = result.rpartition("Final: ")
                if not mark:
                    raise RuntimeError(f"no final transcript for {uid}")
                print(json.dumps(dict(id=uid, text=text.strip())), file=log)
                errors += distance(words(ref), words(text))
                count += len(words(ref))
        size = (app / "Resources/english.tzf").stat().st_size
        print(code, size, len(clips), f"{errors}/{count} WER {errors/count:.2%}",
              f"{time.monotonic()-start:.2f}s including model loads", flush=True)
finally:
    if current != original:
        build(original)
