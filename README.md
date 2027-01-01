# Bloodflow

**Offline dictation for Apple Silicon Macs.** Double-tap **fn**, speak, then tap **fn** once to paste. Watch the words take shape in a floating waveform without leaving your editor.

<p align="center"><img src="docs/hud.png" width="368" alt="Bloodflow showing a live transcript and a red droplet waveform"></p>

**Version three is a [Blood](https://github.com/anomalyco/blood) executable.** The [entry point and event loop](Native/driver.blood) are in Blood. Blood routes recording events, assembles transcripts, decides when to paste and generates the curves for the droplet animation. Objective-C connects it to macOS, including AppKit, AVFoundation, Accessibility and SQLite. [tinyasr](https://github.com/dkaraush/tinyasr) runs locally in Rust. There is no Swift source or SwiftUI dependency in this build.

The first build fetches dependencies. The installed app needs no network connection or API key.

**[Native architecture and measurements](docs/native.md)** · [Version two](https://github.com/jplew/bloodflow/tree/972ba1b) · [Baseline](https://github.com/jplew/bloodflow/tree/v0.7.0) · [Headless dictation in Blood](core/replay.blood)

## Quick start

On an Apple Silicon Mac with macOS 15 or later, install the Xcode 26 command line tools and a stable Rust toolchain with Cargo. Quit any running copy of Bloodflow first. All three builds use the same shortcuts, preferences and local history. Run the following in a checkout.

```sh
./build.sh
open .build/v3/Bloodflow.app
```

| Action | Default |
| --- | --- |
| Start listening | Double-tap fn |
| Finish and paste | Tap fn |
| Paste last completed transcript | ⌃⌘V |
| Cancel and save for recovery | Esc |
| Dismiss Undo | Esc again |
| Discard permanently | × |

## Try it

1. Open Bloodflow.app. Click the waveform icon in the menu bar and choose **Settings…**. Allow Accessibility for the shortcut and paste, and Microphone for dictation. You can also enable both under System Settings → Privacy & Security. Quit and reopen Bloodflow after granting Accessibility if needed.
2. Pause any conflicting Wispr Flow shortcut. In System Settings → Keyboard, choose **Do Nothing** for the Globe key and change the Dictation shortcut if it also uses double fn. Bloodflow observes the shortcut and does not suppress other actions.
3. Focus an empty TextEdit document. Double-tap fn, wait for **Listening…**, speak, then tap fn once to finish and paste. You can also start from the menu and finish with the checkmark. Esc cancels without pasting and offers recovery. The × button or **Discard dictation** discards the take permanently. Esc also reaches the foreground app.
4. Watch the waveform and latest words. Recognition can revise earlier words. In **Settings…**, choose **Scrolling** for a timeline with the newest sound on the right, or **Center Out** for symmetrical ripples. The choice persists across launches. When you stop, Bloodflow copies the final transcript and invokes Paste in the input focused at stop time, even if you started in another app. If there's no suitable input or you switch fields during finalization, the HUD says **Transcript copied**.
5. To paste the last completed transcript again, focus the desired input and press **Control-Command-V** (⌃⌘V) while idle. This works even if you have copied something else since dictating. The shortcut is global. Disable any conflicting shortcut in Wispr Flow or other apps, then reopen the waveform menu to retry registration.

## Recording HUD

Use **Settings → Recording HUD** to switch between Black and Liquid Glass. Each style remembers its own backdrop opacity. The waveform and text stay at full opacity. The optional edge brightens and dims every 4.2 seconds while listening. Reduce Motion disables this animation. Reduce Transparency uses a solid background. Liquid Glass uses native glass on macOS 26 and a translucent material on older supported versions.

Body text is visible by default. Switch **Show live transcript** off in **Settings…** for a compact waveform. Click the drops while dictating to switch layouts, or right-click them for waveform and transcript options if the microphone indicator crowds out the status icon. These settings only affect the display. The panel shows Starting… while the microphone opens. Reduce Motion keeps the short fade and disables the spring and pulse.

## Change the shortcuts

Open the waveform menu → **Settings…** and look under **Keyboard shortcuts**. Choose a single or double tap independently for Start dictation and Finish and paste. Both accept fn or either side of Option, Control and Command. Changes apply immediately and persist across launches. Restore default shortcuts returns to double fn to start and single fn to finish.

A tap fires on release and must be 300 ms or shorter. A double tap must finish within 450 ms of the first release. Other keystrokes cancel a pending tap.

## History and recovery

Open **Dictation History…** in the waveform menu for a searchable log grouped by day. Copy or delete an entry, or clear the history with confirmation. **Copy Recent** lists the newest three entries, including drafts. ⌃⌘V uses the latest completed dictation, including across restarts.

Press **Esc** while listening to stop with no paste or clipboard change. Press Esc again to hide the Undo notice without removing the recording. Click **Undo** within six seconds or open **Dictation History…** and click **Recover** next to the canceled entry. Bloodflow runs recognition again on this Mac and shows the transcript for review. Recovery does not automatically paste. Canceled entries are excluded from ⌃⌘V and Copy Recent until recovered. If recognition fails, retry or delete the entry. Takes canceled before audio arrived may have nothing to save.

Live text is checkpointed locally as it changes. The final result replaces the draft before automatic paste. After a crash, interruption, failed final pass or 10-second finalization timeout, look for a **Draft** badge. The draft may be incomplete or inaccurate. An explicit discard removes the in-progress draft. A crash before any text was recognized may leave no draft.

## Privacy and limits

- During recording, the app buffers 16 kHz mono PCM in memory. Only Esc-canceled takes retain audio on disk (about 1.92 MB per minute), until successful recovery, deletion or clearing history. Ordinary completed takes and deliberate discards do not keep audio. Canceled audio and text transcripts are stored in a local SQLite database under `~/Library/Application Support/Bloodflow/` until deleted. This directory is private to your account by default. The database is not separately encrypted and can be included in backups. The command-line file test prints its results.
- Automatic paste requires Accessibility. Bloodflow skips recognized secure fields and checks for an editable control. When an editor exposes only a container or display buffer, Bloodflow checks for an enabled standard Paste menu command. It uses the same logic for every application and for both fn and ⌃⌘V. If the HUD says to enable Accessibility, grant it to the installed app in System Settings → Privacy & Security → Accessibility. Custom editors and terminals can expose incomplete focus information. A sent shortcut does not confirm insertion.
- Completed transcripts and ⌃⌘V replace the system clipboard with plain text. Clipboard managers may retain this text. Clearing the last transcript in Bloodflow does not clear the clipboard. Avoid dictating secrets.
- The system permission grants, physical fn behavior, microphone quality and insertion into each editor need a hands-on check. No language auto-detection, personalized vocabulary or rewriting yet.

## Build and test

Use Xcode 26 Command Line Tools with the macOS 26 SDK, stable Rust with Cargo (edition 2024), and Python 3 for the silence test.

```sh
./test.sh
open .build/v3/Bloodflow.app
# To test a local audio file without the microphone or pasting
.build/v3/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe path/to/sample.wav
```

`./build.sh` builds the app alone. The first build downloads the Blood 0.0.28 macOS arm64 compiler and selected tinyasr sources and model files, verified against the pinned hashes in scripts/. Subsequent builds use .deps/. Builds use SIGN_IDENTITY if provided, then the identity stored in the local ignored file .deps/sign-identity, otherwise ad hoc signing. Changing identities or rebuilding ad hoc may require re-enabling Accessibility and Microphone.

- **Native/driver.blood** owns startup, the main loop, the settings form, menu composition and the actions dispatched to macOS.
- **core/** contains the portable logic. Run `cd core && ../.deps/blood/blood test` after building to run those tests headlessly.
- **Native/*.m** implements the macOS services. The build generates a C header from the core, compiles these files to a static archive, then runs `blood build` on the combined program.
- **test.sh** builds an isolated check app, runs the real event loop against simulated keyboard and decoder events, tests disposable history and recovery, then tests the release app against synthetic speech and silence. The checks do not use the microphone or your dictation database.
- **scripts/fetch.sh** pins tinyasr commit 388ffb2eb7d3ba39d9c6b39272f2d6a47b1dc454. English uses en-km, Silero VAD and tinypar. Use `BLOODFLOW_MODEL=en-ru-uk ./build.sh` for the original speech pack. The pinned choices are in `scripts/models.files`. Upstream license files are copied into the app resources.

For an optional cross-process paste test, run `./scripts/test-paste.sh` from a terminal with Accessibility permission. It briefly focuses three test windows and uses private pasteboards.


## Shipping size

Run `python3 scripts/size.py` for installed file sizes and a temporary ZIP estimate. The executable includes the linked tinyasr inference code. The model files are measured separately. Local history, development tools and build intermediates are outside the bundle.
