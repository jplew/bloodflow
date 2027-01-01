# Bloodflow v0.9 · Native experiment

The [Blood program](../Native/driver.blood) owns the lifetime of the process. The [build](../build.sh) generates a C header, compiles the macOS services with Clang, then calls Blood 0.0.28 to link the final executable. The release app contains no Swift sources and has no direct link to SwiftUI or the Swift runtime.

This takes its cue from [Switchblade](https://github.com/anomalyco/switchblade/blob/dev/docs/ARCHITECTURE.md). Bloodflow keeps native AppKit controls and Core Animation. The Objective-C layer is substantial. It implements window construction, drawing, capture and resampling, the tinyasr C interface, Accessibility, hotkeys and SQLite. Rust still performs speech inference.

## Follow a dictation

1. AppKit waits for an event and passes it to Blood. The [keyboard router](../core/desktop.blood) and [gesture recognizer](../core/main.blood) handle the configured modifier taps. Blood issues a recording ticket and requests permission.
2. The [driver](../Native/driver.blood) displays the HUD and starts capture. The [audio adapter](../Native/Audio.m) copies buffers onto a serial queue. Blood [assembles the transcript](../core/transcript.blood) and computes [waveform samples and Bézier curves](../core/motion.blood).
3. On stop, the adapter snapshots the focused control. The [session](../core/session.blood) accepts a single completion with a matching ticket. The host saves the text, copies it and rechecks focus and clipboard version before delivery.
4. Esc invalidates the ticket. The host drains the audio and saves the take for recovery. A second Esc dismisses Undo. The same SQLite schema and preference keys work across the three builds.

## Measured on Apple M3 Pro

Version two is [972ba1b](https://github.com/jplew/bloodflow/tree/972ba1b) with the same en-km pack as version three. Decimal MB include signed app files. The ZIP figures come from ditto. Both versions include 37.63 MB of models.

| Measurement | Version two | Version three |
| --- | ---: | ---: |
| Executable with inference | 2.49 MB | 1.26 MB |
| App bundle | 40.17 MB | 38.93 MB |
| ZIP | 33.87 MB | 33.38 MB |
| Half opacity, warm median | 52.1 / 51.2 ms | 51.0 / 49.3 ms |
| 90% opacity, warm median | 76.6 / 75.3 ms | 74.5 / 73.6 ms |
| 90% opacity, warm p95 | 79.8 / 78.2 ms | 79.9 / 78.1 ms |
| Word error rate, file by file | 91 / 1,150 | 91 / 1,150 |

**The main win was executable size.** The 60 ms fade and 460 ms settling animation stayed the same. Each timing pair shows two runs of 20 warm panel displays with the order reversed, after one initial display per process. Both harnesses poll Core Animation presentation opacity. Variation between runs is large enough that the small median advantage is inconclusive. These timings exclude keyboard input, audio setup and physical screen scanout.

Final transcripts matched exactly for all 73 [LibriSpeech sample clips](https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy) when each file ran in a fresh process. Both versions scored 7.91% word error. The [previous trial](experiment.md) reused a loaded model and scored 7.83%. This is one speaker reading clean English. It gives limited evidence about spontaneous speech or technical vocabulary.

## Reproduce

Run in a logged-in Mac desktop session. The optional paste test focuses three disposable windows and uses private pasteboards. The HUD benchmark briefly displays the panel. The speech benchmark uses uv and downloads public speech samples.

```sh
./test.sh
./scripts/test-paste.sh
Bench/hud.sh
Bench/size.sh
uv run Bench/ASR/compare.py --pack en-km
```

For the paired comparison, build the version two benchmark with `Bench/hud.sh` in a separate checkout of 972ba1b. Pass its absolute `.build/hud-bench/tuned` executable path to this branch's `Bench/hud.sh`. The current branch builds and runs independently of that checkout.

Before treating the branch as a replacement, check fn on a physical keyboard, actual mic startup, insertion in the editors you use, and recovery of a long canceled recording. Never run both menu bar builds simultaneously.
