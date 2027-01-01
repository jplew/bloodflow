# Version two · Blood-first experiment

These results, file links and reproduction commands refer to [the version two checkout](https://github.com/jplew/bloodflow/tree/972ba1b). See [version three](native.md) for the current build.

Try [the entire dictation loop](https://github.com/jplew/bloodflow/blob/972ba1b/core/replay.blood) as a Blood test. It feeds the same handlers used in the Mac app a double tap, an interim “Blood flow”, a single tap and a revised “Bloodflow.” Only the revised text becomes eligible for paste. The test needs no microphone, Accessibility grant or downloaded speech model.

## Where Blood ends and macOS begins

[Switchblade](https://github.com/anomalyco/switchblade/blob/dev/docs/ARCHITECTURE.md) puts application decisions and view descriptions in Blood, with replaceable desktop services and its own renderer. Bloodflow takes the separation of decisions from system calls. It keeps a Swift entry point, native AppKit controls and Core Animation for the HUD.

| Boundary | Blood owns | Host supplies |
| --- | --- | --- |
| [Gesture](https://github.com/jplew/bloodflow/blob/972ba1b/core/main.blood) and [session](https://github.com/jplew/bloodflow/blob/972ba1b/core/session.blood) | Tap timing, transitions, permission callbacks, cancellation, timeout, stale results and delivery eligibility | Key events, permissions, audio capture, timers and execution of actions |
| [Transcript](https://github.com/jplew/bloodflow/blob/972ba1b/core/transcript.blood) | Decode tinyasr event JSON, join words, retain committed text and replace partials | Rust inference, storage buffers and history |
| [Motion](https://github.com/jplew/bloodflow/blob/972ba1b/core/motion.blood) and [layout](https://github.com/jplew/bloodflow/blob/972ba1b/core/panel.blood) | Attack and release, timestamp interpolation, centered and scrolling waves, drop geometry, spring poses, layout and accessibility overrides | Display clock, layer drawing, preferences and window placement |

Every recording has a ticket. Canceling advances the ticket before Swift drains the decoder. Audio can still be saved for recovery. An old completion arriving during the next recording cannot authorize a paste. The main thread owns the session and waveform. A serial decoder queue owns the transcript. The generated C header describes the shared data and the host owns the buffers.

## HUD timing

Measured on an M3 Pro, macOS 26.5.1, Swift 6.2.3 and Blood 0.0.28. Two runs per variant, in forward and reverse order, each with one first show and 20 warm shows. Other rendering and recognition jobs were active. Each pair below gives the two run medians in milliseconds. The last column gives the two 95th percentiles.

| Expanded glass HUD | Submit | Half opacity | 90% opacity | 90% opacity p95 |
| --- | ---: | ---: | ---: | ---: |
| v0.7, 95 ms fade | 8.5 / 8.3 | 67.8 / 68.1 | 105.7 / 106.3 | 107.4 / 109.2 |
| Blood, same fade and optimizer | 3.2 / 7.5 | 60.0 / 66.4 | 98.4 / 104.2 | 109.0 / 116.8 |
| Blood, 60 ms fade and size optimization | 3.2 / 3.6 | 42.3 / 44.9 | 66.3 / 68.2 | 68.2 / 75.6 |

The tuned HUD reached half opacity about 23–26 ms earlier. Most of that change comes from shortening the fade. Both Blood variants prepare the hidden panel at launch. The 460 ms settling motion stays intact. The app now submits a “Starting…” frame before synchronous audio setup and changes the label to “Listening…” when capture starts.

Timing starts at the call to show the panel. The harness flushes Core Animation and polls presentation-layer opacity at roughly 1 ms intervals. Hardware display scanout, physical fn events, Accessibility queries, mic startup and audio decoding are outside this measurement. First-show samples are logged separately because the hidden preparation shifts work to launch.

The waveform benchmark feeds identical levels and timestamps to each implementation. The scrolling calculation took 623–792 ns per frame in Swift and 371–382 ns in the tuned build. Center Out took 417–546 ns and 258–259 ns respectively. Both checksums matched across all variants. These are algorithm timings from 21 batches of 10,000 updates per mode, excluding drawing. Even the slower calculation costs less than a microsecond per frame.

## Package size

Decimal MB, rounded from signed arm64 file lengths. The executable includes the inference runtime. The ZIP includes metadata from `ditto`. History, SDKs and build products stay outside the app.

| Build | Executable | Model pack | Installed | ZIP |
| --- | ---: | ---: | ---: | ---: |
| v0.7 | 3.36 | 38.26 | 44.68 | 37.29 |
| v0.7 with the new compiler flags | 2.43 | 38.26 | 43.74 | 37.12 |
| Blood with original en-ru-uk | 2.49 | 38.26 | 43.81 | 37.15 |
| Blood with en-fa | 2.49 | 34.62 | 40.17 | 33.86 |
| Blood with en-km | 2.49 | 34.62 | 40.17 | 33.87 |

The build now uses Swift whole-module optimization, `-Osize` and `strip -x` before signing. With the same flags, moving logic into Blood added about 61 KB to the executable. Switching speech packs had much more impact. All builds also include 2.20 MB of voice detection and 0.81 MB of paragraph formatting.

## English recognition

The model trial uses all 73 clips from the [LibriSpeech clean validation sample](https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy), 481 seconds of read English from one speaker. Each [tinyasr](https://github.com/dkaraush/tinyasr) pack ran with English selected, the same four-thread decoder, beam width four, VAD, paragraph model and v0.7 transcript code. Word error rate divides substitutions, insertions and deletions by the number of reference words. Scoring ignores case and punctuation, removes apostrophes and keeps digits as written. It does not reward paragraphing or measure latency to the first word.

| Pack | Speech file, bytes | Word errors / 1,150 | Error rate |
| --- | ---: | ---: | ---: |
| en-ru-uk, original | 38,257,705 | 90 | 7.83% |
| en-km | 34,618,350 | 90 | 7.83% |
| en-fa | 34,619,127 | 100 | 8.70% |
| en-es-it-pt | 36,923,569 | 107 | 9.30% |

**Try en-km for a smaller package.** It reduced the installed size by 10.1% against v0.7 including the compiler changes. The two leading packs tied on total errors but produced different words on 22 clips after normalization. Their errors need separate review for real dictation.

A concurrent smoke test reused a scratch path in the first comparison and affected the logged en-km file size. The harness now separates packs, renderers and clip counts. I verified the size against the decompressed pinned file and reran en-km on all 73 clips with the Blood renderer. It scored the same 90 errors. The two en-km runs agreed exactly on 72 transcripts and differed by one letter in a name on the remaining clip. The cause of that difference is unconfirmed. Background jobs varied throughout the trial, so the log's decode times are unsuitable for ranking engines.

This is a small, single-speaker comparison. A few unusual names or number formats can change the ranking. It cannot establish accuracy for conversational corrections, technical vocabulary, accents or a noisy office. The default retains the existing pack so the architecture comparison holds recognition constant.

### Other engines

[Whisper tiny.en Q5_1](https://huggingface.co/ggerganov/whisper.cpp/tree/main) weighs about 32.2 MB before runtime code. The [whisper.cpp streaming example](https://github.com/ggml-org/whisper.cpp/blob/master/examples/stream/README.md) works on repeated audio windows. [Moonshine](https://github.com/moonshine-ai/moonshine) is another candidate built for low-latency streaming. Neither engine was timed here. A useful follow-up would measure time to first stable words, final correction quality and total bundle size on the same audio. The current engine already emits incremental words and full-context replacements and supports offline recovery.

## Reproduce

Use a checkout with the `v0.7.0` tag available, the dependencies in the [README](https://github.com/jplew/bloodflow/blob/972ba1b/README.md) and a logged-in Mac desktop. The HUD benchmark briefly shows the nonactivating panel. The model comparison uses [uv](https://docs.astral.sh/uv/) and downloads the public sample, DuckDB and selected packs into local caches. No private dictations are involved.

```sh
./test.sh
Bench/hud.sh 20
BENCH_REVERSE=1 Bench/hud.sh 20
Bench/size.sh
uv run Bench/ASR/compare.py
uv run Bench/ASR/compare.py --current --pack en-km
BLOODFLOW_MODEL=en-km ./test.sh
python3 scripts/size.py
```

`--limit 2` makes the recognition trial a quick smoke test. Run `./build.sh` to restore the default build. The chosen pack is recorded under `BloodflowSpeechModel` in the built Info.plist. Only one pack ships in a build.
