<p align="center">
  <img src="docs/bloodflow.png" alt="Bloodflow. Dictation that stays on your Mac. The live transcript crosses out Thursday and replaces it with Friday." width="960">
</p>

# Bloodflow

**Double-tap fn. Speak. Tap fn once.** Your words appear at the cursor, and whatever you copied earlier is still on your clipboard.

I wanted to see if I could replace my dictation subscription with a tiny Mac app written in [Blood](https://github.com/anomalyco/blood). I used it for a full day of work. The part that won me over was watching it catch a correction mid-sentence.

Say **“Let's ship on Thursday. Sorry, Friday.”** Pause for a beat. With [local cleanup](#add-live-corrections) enabled, Thursday fades out in red and Friday appears in mint. Keep talking.

[Build it](#build-it) · [Set up live corrections](#add-live-corrections) · [User guide](docs/guide.md) · [Benchmarks](docs/native.md#current-build-on-apple-m3-pro) · [Read the Blood entry point](Native/driver.blood)

## What you get

- **Offline English dictation.** [tinyasr](https://github.com/dkaraush/tinyasr) streams text as you speak. After setup, you can turn off Wi-Fi and keep going. No account, API key, word cap or subscription.
- **A way back when focus moves.** Click the field you meant to use and press **⌃⌘V**. Search Dictation History for older text. Hit **Esc** by accident? Click **Undo** or recover the recording later.
- **Your vocabulary.** Teach the personal dictionary that “blood flow” means “Bloodflow”. Use Settings or let your agent run [`bloodflow learn Bloodflow "blood flow"`](docs/guide.md#dictionary-cli). It works in the live preview and final text, even with cleanup off.
- **A HUD you can tune.** Watch the red drops scroll or ripple from the center. Resize the transcript, switch to glass, or hide the words and keep just the waveform.

## What it costs to run

Bloodflow charges **$0 per month**. If it replaces a $15 monthly dictation plan like [Wispr Flow Pro billed monthly](https://wisprflow.ai/pricing), that's **$180 a year** in subscription fees saved. You supply the Mac. Bloodflow focuses on dictation and leaves meeting notes and team services to other tools.

| Measured on an Apple M3 Pro | Result |
| --- | ---: |
| Installed app, including speech models | **39.5 MB** |
| Speech recognition weights alone | 34.6 MB |
| Executable, including inference code | 1.31 MB |
| Warm HUD opening to 90% opacity, median | **~68 ms** |
| Optional English cleanup model and runtime | ~1 GB extra |

The timing measures how quickly the panel appears. Recognition runs separately. [See the breakdown and reproduce the measurements.](docs/native.md#current-build-on-apple-m3-pro)

## Build it

For **Apple Silicon and macOS 15+**. Install the Xcode 26 Command Line Tools with the macOS 26 SDK and [stable Rust with Cargo](https://rustup.rs/). Quit any earlier copy of Bloodflow first.

```sh
git clone https://github.com/jplew/bloodflow.git
cd bloodflow
./build.sh
open .build/v3/Bloodflow.app
```

The first build downloads the pinned Blood compiler, tinyasr sources and model files. Open the striped drop in the menu bar, choose **Settings**, and allow Microphone and Accessibility. If double-tapping fn also triggers macOS Dictation or another app, change that shortcut or pick different keys in Bloodflow.

| Shortcut | Action |
| --- | --- |
| fn twice | Start dictation |
| fn once | Finish and insert |
| ⌃⌘V | Insert the last completed dictation |
| Esc | Cancel and save for recovery |
| Esc again | Dismiss the Undo prompt |

## Add live corrections

The base app works on its own. To try [Vedu Scribe 0.8B](https://huggingface.co/heyvedu/vedu-scribe-0.8b), install [uv](https://docs.astral.sh/uv/) and run this once from the repository.

```sh
./scripts/install-vedu.sh
```

Enable **Settings → Dictation cleanup → Vedu Scribe · English**. With the live transcript visible, a short pause gives Vedu a chance to clean up the latest phrase using MLX on your Mac. On stop, it gets a fresh pass at the full text. If it times out, Bloodflow keeps the original with your dictionary spellings. Check important names and numbers against **Original** in History.

## Where your voice goes

Bloodflow runs recognition and cleanup on your Mac. It sends no audio or transcripts to a transcription service. The app you dictate into can still sync or share the text you insert.

Text history stays in a local SQLite database until you delete it. Bloodflow keeps canceled audio until you recover or delete the take. Completed audio is discarded by default. Optional debug recordings are limited to seven days and 100 MB. Local files can contain sensitive text and audio. [Storage, backups and deletion](docs/guide.md#privacy-and-limits)

Only explicit Copy actions change your clipboard. Some editors expose limited Accessibility support. Bloodflow can type into those editors in small chunks, replacing line breaks and tabs with spaces. If insertion fails, the full formatted result stays in History.

## Built in Blood

Inspired by [Switchblade](https://github.com/anomalyco/switchblade), Bloodflow starts in [Blood](Native/driver.blood). Blood owns the event loop, [recording state](core/session.blood), [transcript assembly](core/transcript.blood) and even the [Bézier curves for the drops](core/motion.blood). Objective-C connects those decisions to AppKit, audio, Accessibility and SQLite. Rust runs tinyasr. The optional MLX helper uses Python.

| Version | Architecture |
| --- | --- |
| [V1 · Swift](https://github.com/jplew/bloodflow/tree/v1-swift) | Swift app with a Blood gesture and session core |
| [V2 · Blood first](https://github.com/jplew/bloodflow/tree/v2-blood-first) | Blood takes over transcript policy and animation, Swift hosts the UI |
| [V3 · Native](docs/native.md) | Blood executable, AppKit services, no Swift or SwiftUI dependency |

Curious how it works? [Follow one dictation from the first tap to insertion](core/replay.blood), or [run the tests](docs/guide.md#build-and-test).

If Bloodflow earns a spot in your menu bar, **star the repo**. If it misses a word, [open an issue](https://github.com/jplew/bloodflow/issues) with a short, non-sensitive example. Please keep private recordings and debug reports off GitHub.
