# Bloodflow user guide

[Back to Bloodflow](../README.md) · [Architecture and benchmarks](native.md)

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

1. Open Bloodflow.app. Click the striped drop in the menu bar and choose **Settings…**. Allow Accessibility for the shortcut and paste, and Microphone for dictation. You can also enable both under System Settings → Privacy & Security. Quit and reopen Bloodflow after granting Accessibility if needed.
2. Pause any conflicting Wispr Flow shortcut. In System Settings → Keyboard, choose **Do Nothing** for the Globe key and change the Dictation shortcut if it also uses double fn. Bloodflow observes the shortcut and does not suppress other actions.
3. Focus an empty TextEdit document. Double-tap fn, wait for **Listening…**, speak, then tap fn once to finish and paste. You can also start from the menu and finish with the checkmark. Esc cancels without pasting and offers recovery. The × button or **Discard dictation** discards the take permanently. Esc also reaches the foreground app.
4. Watch the waveform and latest words. Recognition can revise earlier words. In **Settings…**, choose **Scrolling** for a timeline with the newest sound on the right, or **Center Out** for symmetrical ripples. The choice persists across launches. When you stop, Bloodflow inserts the transcript directly into the input focused at stop time, even if you started in another app. If there's no suitable input or you switch fields during finalization, the transcript stays in History. Focus an input and press **⌃⌘V** to retry, or click **Copy transcript** on the notice and use **⌘V**. Only a successful explicit copy shows “Transcript copied”.
5. To paste the last completed transcript again, focus the desired input and press **Control-Command-V** (⌃⌘V) while idle. This works even if you have copied something else since dictating. The shortcut is global. Disable any conflicting shortcut in Wispr Flow or other apps, then reopen the Bloodflow menu to retry registration.

## Optional English cleanup

[Vedu Scribe 0.8B](https://huggingface.co/heyvedu/vedu-scribe-0.8b) cleans the final text locally. It can remove fillers and repeated phrases, resolve spoken corrections and format numbers. It can also change meaning. Check names, quantities, commands and negations.

The switch defaults to off. To install the optional pack on Apple Silicon, install [uv](https://docs.astral.sh/uv/) and run `./scripts/install-vedu.sh` once. The installer verifies six model files against pinned hashes and creates a separate Python 3.12 and MLX environment in `~/Library/Application Support/Bloodflow/Vedu`. Allow about 1 GB for the pack and runtime, plus installer caches. The app bundle includes only the small worker script. The model publisher lists the weights under Apache 2.0.

1. In **Settings → Dictation cleanup**, enable **Vedu Scribe · English**. The status should say **Ready · on device** after warmup. Turning it off stops the helper.
2. With **Clean up during pauses** on, the expanded HUD shows words immediately, then asks Vedu to clean the recent phrase after about half a second of quiet. **Highlight live corrections** briefly strikes out removals in red and shows additions in mint. You can disable either behavior. Compact mode skips live cleanup.
3. When you stop, Bloodflow sends the full transcript through a local pipe to the MLX helper. The original with your dictionary spellings is used if the worker is loading, unavailable, times out after two seconds or rejects the output. Very long dictations can fall back to the original.
4. A **Vedu** label in History identifies processed text. If the wording changed, click **Original** to compare and **Cleaned** to switch back. **Copy** copies the displayed version. ⌃⌘V always inserts the last completed result without running cleanup again.

## Personal dictionary

In **Settings → Dictation cleanup → Personal dictionary**, click **Edit dictionary…**. Add one preferred spelling per line. List common mishearings after an equals sign. For example, `Bloodflow = blood flow, blood flo`. A spelling on its own standardizes capitalization. Matching ignores case, respects word boundaries and prefers longer phrases. Blank the list and save to clear all entries.

The dictionary applies to the live preview and the final text even when Vedu is off. If a model rewrite loses a recognized dictionary term, Bloodflow keeps the spelling-corrected input instead. Check **Original** in History for the unedited recognition. **Spelling** marks dictionary-only edits.

### Dictionary CLI

After building the app, run `./scripts/install-cli.sh` once. It creates `~/.local/bin/bloodflow` for the current user. An agent can use that full path if its shell doesn't include `~/.local/bin`. To target a copy elsewhere, pass the absolute path to the app, for example `./scripts/install-cli.sh /Applications/Bloodflow.app`.

```sh
bloodflow learn Bloodflow "blood flow" "blood flo"
bloodflow dictionary test "Try blood flow today."
# Try Bloodflow today.
bloodflow dictionary list
bloodflow dictionary remove Bloodflow
```

Give the preferred spelling first, then each mishearing as a separate argument. Quote multiword phrases. With no aliases, `learn` standardizes capitalization. Repeated calls merge aliases and ignore duplicates. A conflicting alias fails without saving. Use the exact preferred spelling to remove a rule and all its aliases.

The CLI and Settings share the same local dictionary. The running app picks up changes on the next dictation. If Settings was open during an agent update, copy your unsaved edits and reopen the dictionary before merging. The CLI does not start the microphone or load a model. `test` previews the spelling rules alone. Command arguments can appear in shell history or agent logs.

## Recording HUD

Use **Settings → Recording HUD → Transcript width** to resize the single line of live text while dictating. The slider goes from the original 348 points to 1,200 points and defaults to 640. Bloodflow fits the panel to the current screen and remembers your preferred width. The compact waveform and notices keep their original sizes.

Use **Settings → Recording HUD** to switch between Black and Liquid Glass. Each style remembers its own backdrop opacity. The waveform and text stay at full opacity. The optional edge brightens and dims every 4.2 seconds while listening. Reduce Motion disables this animation. Reduce Transparency uses a solid background. Liquid Glass uses native glass on macOS 26 and a translucent material on older supported versions.

The live transcript is visible by default. Switch **Show live transcript** off in **Settings…** for a compact waveform. Click the drops while dictating to switch layouts, or right-click them for waveform and transcript options if the microphone indicator crowds out the status icon. Compact mode also skips the live Vedu pass. The panel shows Starting… while the microphone opens. Reduce Motion keeps the short fade and disables the spring and pulse.

## Change the shortcuts

Open the Bloodflow menu → **Settings…** and look under **Keyboard shortcuts**. Choose a single or double tap independently for Start dictation and Finish and paste. Both accept fn or either side of Option, Control and Command. Changes apply immediately and persist across launches. Restore default shortcuts returns to double fn to start and single fn to finish.

A tap fires on release and must be 300 ms or shorter. A double tap must finish within 450 ms of the first release. Other keystrokes cancel a pending tap.

## History and recovery

Open **Dictation History…** in the Bloodflow menu for a searchable log grouped by day. Copy or delete an entry, or clear the history with confirmation. **Copy Recent** lists the newest three entries, including drafts. ⌃⌘V uses the latest completed dictation, including across restarts.

Press **Esc** while listening to stop with no paste or clipboard change. Press Esc again to hide the Undo notice without removing the recording. Click **Undo** within six seconds or open **Dictation History…** and click **Recover** next to the canceled entry. Bloodflow runs recognition again on this Mac and shows the transcript for review. Recovery does not automatically paste. Canceled entries are excluded from ⌃⌘V and Copy Recent until recovered. If recognition fails, retry or delete the entry. Takes canceled before audio arrived may have nothing to save.

Live text is checkpointed locally as it changes. The final result replaces the draft before automatic paste. After a crash, interruption, failed final pass or 10-second finalization timeout, look for a **Draft** badge. The draft may be incomplete or inaccurate. An explicit discard removes the in-progress draft. A crash before any text was recognized may leave no draft.

## Debug recordings

**Settings → Debug recordings → Save completed dictations locally** is off by default. Turn it on before starting a take to diagnose omissions. With it enabled, History shows **Play audio** and **Show files** for saved takes. If Vedu changed the words, click **Original** to compare. Playback stops when you start dictating.

Each completed take gets a WAV file and a JSON report with the same ID under `~/Library/Application Support/Bloodflow/DebugRecordings/`. They contain your voice and words in plain local files. The folder is excluded from normal macOS backups. The report includes the last live preview, the raw final transcript, the Vedu result when available, the final text and the insertion method attempted. It does not read the destination editor or confirm what appeared there. For a missed word, listen to the WAV, compare each stage, then compare the final text with what the editor received.

Debug files are limited to seven days and 100 MB combined. Oldest pairs go first. Expiry runs at launch, hourly while running and before each save. A recording larger than the entire limit is skipped. Switching off stops new saves. **Delete recordings…** clears the debug files and keeps history and canceled audio. Deleting a history entry removes its debug files, too.

## Privacy and limits

- During recording, the app buffers 16 kHz mono PCM in memory. With debug recordings off, only Esc-canceled takes retain audio on disk (about 1.92 MB per minute), until successful recovery, deletion or clearing history. Deliberate discards never save debug recordings. Canceled audio has no automatic expiry or size cap. Deleting or recovering a take frees its audio pages for reuse within SQLite, so the file may keep its previous size. Canceled audio and text transcripts (including originals for Vedu results) are stored in a local SQLite database under `~/Library/Application Support/Bloodflow/` until deleted. This directory is private to your account by default. The database is not separately encrypted and can be included in backups. The command-line file test prints its results.
- Automatic paste requires Accessibility. Bloodflow skips recognized secure fields and checks for an editable control. When an editor exposes only a container or display buffer, Bloodflow checks for an enabled standard Paste menu command. It uses the same logic for every application and for both fn and ⌃⌘V. If the HUD says to enable Accessibility, grant it to the installed app in System Settings → Privacy & Security → Accessibility. Custom editors and terminals can expose incomplete focus information. If the editor cannot replace the selection through Accessibility, Bloodflow sends Unicode keyboard events in small groups about 30 ms apart. Keep focus in the same input until insertion finishes. Some editors ignore them. When only keyboard events are available, Bloodflow replaces runs of line breaks and tabs with a space to avoid sending Return or Tab. History, explicit Copy and direct Accessibility insertion preserve the original formatting.
- Dictation and ⌃⌘V leave the clipboard untouched. Only **Copy transcript** on the HUD, **Copy last transcript**, **Copy Recent** and **Copy** in History put plain text on the clipboard. Clipboard managers may retain this text. Clearing the last transcript in Bloodflow does not clear the clipboard. Avoid dictating secrets.
- The system permission grants, physical fn behavior, microphone quality and insertion into each editor need a hands-on check. Language auto-detection is not available.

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
- `Native/*.m` implements the macOS services. The build generates a C header from the core, compiles these files to a static archive, then runs `blood build` on the combined program.
- **test.sh** builds an isolated check app, runs the real event loop against simulated keyboard and decoder events, tests disposable history and recovery, then tests the release app against synthetic speech and silence. The checks do not use the microphone or your dictation database.
- **scripts/fetch.sh** pins tinyasr commit 388ffb2eb7d3ba39d9c6b39272f2d6a47b1dc454. English uses en-km, Silero VAD and tinypar. Use `BLOODFLOW_MODEL=en-ru-uk ./build.sh` for the original speech pack. The pinned choices are in `scripts/models.files`. Upstream license files are copied into the app resources.

With the optional pack installed, `BF_TEST_VEDU=1 ./test.sh` also exercises local cleanup, timeout recovery and reinsertion.

For an optional cross-process paste test, run `./scripts/test-paste.sh` from a terminal with Accessibility permission. It briefly focuses disposable test windows and checks that the system clipboard change count stays constant.


## Shipping size

Run `python3 scripts/size.py` for installed file sizes and a temporary ZIP estimate. The executable includes the linked tinyasr inference code. The model files are measured separately. Local history, development tools and build intermediates are outside the bundle.
