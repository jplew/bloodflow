# /// script
# dependencies = ["duckdb==1.4.3"]
# ///
"""Run from the repository root after ./build.sh, using uv run Bench/ASR/compare.py."""
import argparse
import gzip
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
parser.add_argument("--current", action="store_true", help="Use this branch instead of the v0.7 transcript renderer")
parser.add_argument("--limit", type=int, default=73, choices=range(1, 74), metavar="1-73")
args = parser.parse_args()
renderer = "blood" if args.current else "baseline"
work = Path(".build") / f"asr-{renderer}-{args.pack or 'all'}-{args.limit}"
work.mkdir(parents=True, exist_ok=True)
dataset = work / "clean.parquet"
if not dataset.exists():
    subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", dataset,
                    "https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy/"
                    "resolve/5be91486e11a2d616f4ec5db8d3fd248585ac07a/clean/validation-00000-of-00001.parquet"], check=True)
if hashlib.sha256(dataset.read_bytes()).hexdigest() != "4e69a06fa5edc90921e5e7e39a7084881f8b3ed9c805c574f4f39c6fde27c603":
    sys.exit("unexpected dataset")
rows = duckdb.sql("SELECT id, text, audio.bytes FROM '.build/trials/clean.parquet' ORDER BY id").fetchall()[:args.limit]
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

# Pin the renderer for the model comparison to separate model changes from
# transcript assembly. The optional current run uses the Blood renderer.
source = Path("Sources/Recognition.swift")
resource = "english.tzf"
if not args.current:
    source = work / "Recognition.swift"
    source.write_bytes(subprocess.check_output(["git", "show", "v0.7.0:Sources/Recognition.swift"]))
    resource = "en-ru-uk.tzf"

subprocess.run(["swiftc", "-O", "-import-objc-header", "Sources/Bridge.h", "-I", ".build",
                "-I", ".deps/asr/include", source, "Bench/ASR/main.swift",
                ".build/libcore.a", ".deps/asr/target/release/libtinyasr.a", "-o", work/"decode"], check=True)
for name in packs:
    pack = Path(".deps/asr") / name
    code = pack.stem.removesuffix(".tzf")
    if args.pack and args.pack != code:
        continue
    subprocess.run(["bash", "scripts/fetch.sh", code], check=True)
    assets = work / code
    assets.mkdir(exist_ok=True)
    # Keep the production resource name. Only the bytes in the speech pack vary.
    for target, source in [(resource, pack), ("silero_vad.onnx", pack.parent/"silero_vad.onnx.gz"),
                           ("tinypar.tpar", pack.parent/"tinypar.tpar.gz")]:
        (assets/target).write_bytes(gzip.decompress(source.read_bytes()))
    results = subprocess.check_output([work/"decode", assets, *clips], text=True)
    (work/(pack.stem+f".{len(rows)}.jsonl")).write_text(results)
    data = [json.loads(line) for line in results.splitlines()]
    assert len(data) == len(rows)
    errors = sum(distance(words(ref), words(out["text"])) for (_, ref, _), out in zip(rows, data))
    count = sum(len(words(ref)) for _, ref, _ in rows)
    duration = sum(out["seconds"] for out in data)
    elapsed = sum(out["elapsed"] for out in data)
    print(pack.stem, (assets/resource).stat().st_size, len(data), f"{duration:.1f}s",
          f"{errors}/{count} WER {errors/count:.2%} RTF {elapsed/duration:.3f}", flush=True)
