# Inside Bloodflow

The [Blood program](../Native/driver.blood) owns the lifetime of the process. The [build](../build.sh) generates a C header, compiles the macOS services with Clang, then calls Blood 0.0.28 to link the final executable. The release app contains no Swift sources and has no direct link to SwiftUI or the Swift runtime.

This takes its cue from [Switchblade](https://github.com/anomalyco/switchblade/blob/dev/docs/ARCHITECTURE.md). Bloodflow keeps native AppKit controls and Core Animation. The Objective-C layer is substantial. It implements window construction, drawing, capture and resampling, the tinyasr C interface, Accessibility, hotkeys and SQLite. Rust still performs speech inference.

## Follow a dictation

1. AppKit waits for an event and passes it to Blood. The [keyboard router](../core/desktop.blood) and [gesture recognizer](../core/main.blood) handle the configured modifier taps. Blood issues a recording ticket and requests permission.
2. The [driver](../Native/driver.blood) displays the HUD and starts capture. The [audio adapter](../Native/Audio.m) copies buffers onto a serial queue. Blood [assembles the transcript](../core/transcript.blood) and computes [waveform samples and Bézier curves](../core/motion.blood).
3. On stop, the adapter snapshots the focused control. The audio adapter waits up to 160 ms for pending microphone buffers and uses host timestamps to retain only frames before the cutoff. The [session](../core/session.blood) accepts a single completion with a matching ticket. The host saves the text and rechecks focus before insertion. Both automatic delivery and ⌃⌘V use AXSelectedText or targeted Unicode keyboard events. The keyboard fallback converts line breaks and tabs to spaces in its outgoing text only. If insertion fails, the HUD offers an explicit Copy of the complete formatted transcript. Only explicit Copy actions write to the pasteboard.
4. Esc invalidates the ticket. The host drains the audio and saves the take for recovery. A second Esc dismisses Undo. The optional cleanup layer adds an originals table keyed by dictation ID. Deleting the history entry deletes its original too.

### Clipboard-free insertion

When a field cannot accept AXSelectedText, Bloodflow sends at most 20 UTF-16 units per event. Some inputs reduce an event starting with a space to one Space keystroke. The sender moves the boundary to keep text from following a leading space in the same event. It preserves standalone spaces, checks focus between events and never invokes the destination's Paste command. The disposable editor in `scripts/test-paste.sh` reproduces this behavior. A delivery attempt in the debug report does not prove acceptance by the editor.

### Optional cleanup

Blood checks the microphone level and text revisions for each live update. A [pause](../core/desktop.blood) requires 480 ms of quiet and 250 ms without a text revision. The [live preview](../Native/Live.m) limits inference to the recent phrase and compares up to 48 words per version. A new hypothesis, a change to cleanup settings or a session transition invalidates delayed edits. Only the label animates. Live suggestions never overwrite the raw checkpoint.

After the decoder produces final text, Blood validates the recording ticket before requesting cleanup. With Vedu enabled the host checkpoints the raw text and retains the audio in memory until delivery or cancellation. A private pipe connects the [macOS service](../Native/Cleanup.m) to a [Python MLX worker](../Native/vedu.py) loaded from a local installation. The worker receives text for the recent phrase or the final dictation. It never receives clipboard contents or application context. Preview and final messages have separate IDs. A final request supersedes a pending preview and uses fresh input. The personal dictionary is applied locally before and after cleanup. A failed, late or rejected reply falls back to the original. Escape still invalidates the ticket. The worker runs with Hugging Face offline mode enabled.

### Diagnosing omissions

The [debug archive](../Native/DebugArchive.m) stores the same 16 kHz mono signed PCM used for recovery in a standard WAV container. A JSON file records the recognition and cleanup stages and the insertion route. Both files share the SQLite entry ID. The archive uses a separate serial queue, a seven-day expiry and a 100 MB budget. It leaves the recovery table alone. To rerun recognition on a saved file, use `.build/v3/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe "/path/to/take.wav"`. This prints text locally and bypasses Vedu.

## Current build on Apple M3 Pro

Bloodflow 0.9.1, macOS 26.5.1, Blood 0.0.28, arm64 release build with the en-km pack. The size script counts file lengths in decimal MB. ZIP is a local estimate made with `ditto`.

| Component | Size |
| --- | ---: |
| tinyasr speech weights | 34.62 MB |
| Silero voice activity detector | 2.20 MB |
| tinypar paragraph formatting | 0.81 MB |
| Executable including inference code | 1.31 MB |
| Icons, notices, worker script and other files | 0.57 MB |
| **Installed app** | **39.51 MB** |
| Compressed app | 33.92 MB |

The [optional Vedu pack](guide.md#optional-english-cleanup) and its MLX environment used about 1 GB combined on this machine. History, compiler, installer caches and build files are separate. The [second prototype](experiment.md) used the same speech pack with a 2.49 MB executable. The current executable is about 47% smaller. Most of the bundle is still model data.

| HUD benchmark | Run 1 | Run 2 |
| --- | ---: | ---: |
| First show to 90% opacity | 79.50 ms | 67.47 ms |
| Warm median to submit | 1.37 ms | 1.37 ms |
| Warm median to 50% opacity | 44.17 ms | 44.14 ms |
| Warm median to 90% opacity | 68.49 ms | 68.10 ms |
| Warm p95 to 90% opacity | 69.58 ms | 69.35 ms |

Each run of [the benchmark](../Tests/Checks.m) opens the default 640-point panel once, then samples 20 warm openings. The timer starts when the app asks to display the HUD and observes Core Animation presentation opacity. It excludes shortcut detection, microphone startup, recognition and display scanout. The panel fades in over 60 ms and the spring settles over 460 ms.

## Earlier paired experiment on Apple M3 Pro

These are the original V2 and [early V3](https://github.com/jplew/bloodflow/tree/3ac8877) measurements, before optional cleanup and the new icon.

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

Run in a logged-in Mac desktop session. The optional paste test focuses disposable windows and checks that the clipboard change count stays constant. The HUD benchmark briefly displays the panel. The speech benchmark uses uv and downloads public speech samples.

```sh
./test.sh
./scripts/test-paste.sh
Bench/hud.sh
Bench/size.sh
uv run Bench/ASR/compare.py --pack en-km
```

For the paired comparison, build the version two benchmark with `Bench/hud.sh` in a separate checkout of 972ba1b. Pass its absolute `.build/hud-bench/tuned` executable path to this branch's `Bench/hud.sh`. The current branch builds and runs independently of that checkout.

Before treating the branch as a replacement, check fn on a physical keyboard, actual mic startup, insertion in the editors you use, and recovery of a long canceled recording. Never run both menu bar builds simultaneously.
