import AppKit
import AVFoundation

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let hud = HUD()
    private var capture = Capture()
    private var take: AudioTake?
    private var localEscape: Any?
    private var shortcuts = Shortcuts.load()
    private var taps = TapDetector()
    private let settingsWindow = SettingsWindow()
    private var monitor: Any?
    private let history = History()
    private let historyWindow = HistoryWindow()
    private var last: String { history.entries.first { !$0.draft }?.text ?? "" }
    private let pasteShortcut = PasteShortcut()
    private var generation = 0
    private enum Phase: Int32 { case idle, starting, listening, finishing }
    private enum Event: Int32 { case toggle, ready, cancel, delivered }
    private var phase = Phase.idle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        let waveSettings = NSMenu()
        waveSettings.delegate = self
        hud.wave.menu = waveSettings
        pasteShortcut.onPress = { [weak self] in self?.pasteLast() }
        pasteShortcut.register()
        icon()
        hud.onCancel = { [weak self] in self?.cancel() }
        hud.onDone = { [weak self] in self?.toggle() }
        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(interrupted(_:)), name: event, object: nil)
        }
        capture.warmUp()
        installMonitor()
        localEscape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, !event.isARepeat, self?.handleEscape() == true { return nil }
            return event
        }
        if !AXIsProcessTrusted() { requestAccessibility() }
    }

    private func icon() {
        let active = phase != .idle
        status.button?.image = NSImage(systemSymbolName: active ? "stop.circle.fill" : "waveform",
                                       accessibilityDescription: "Bloodflow")
        status.button?.contentTintColor = active ? .systemRed : nil
        status.button?.toolTip = active
            ? "Bloodflow · \(shortcuts.finish.title) to finish"
            : "Bloodflow · \(shortcuts.start.title) to start"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu !== status.menu {
            for mode in WaveMode.allCases {
                let choice = menu.addItem(withTitle: mode.rawValue, action: #selector(selectWave(_:)), keyEquivalent: "")
                choice.target = self
                choice.state = hud.wave.mode == mode ? .on : .off
            }
            if menu === hud.wave.menu {
                menu.addItem(.separator())
                addTranscriptSetting(to: menu)
            }
            return
        }
        pasteShortcut.register()
        func add(_ title: String, _ action: Selector? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        if phase == .idle { add("Start dictation     \(shortcuts.start.title)", #selector(toggle)) }
        if phase == .listening { add("Finish and paste     \(shortcuts.finish.title)", #selector(toggle)) }
        if phase != .idle { add("Discard dictation", #selector(cancel)) }
        let pasteTitle = pasteShortcut.registered ? "Paste last transcript     ⌃⌘V" : "Paste last transcript"
        add(pasteTitle, last.isEmpty || phase != .idle ? nil : #selector(pasteLast))
        if !last.isEmpty {
            add("Copy last transcript", #selector(copyLast))
        }
        menu.addItem(.separator())
        add("Dictation History…", #selector(showHistory))
        if history.warning != nil { add("History storage issue · Open history") }
        let recentEntries = history.entries.lazy.filter { !$0.canceled }.prefix(3)
        if !recentEntries.isEmpty {
            let recent = menu.addItem(withTitle: "Copy Recent", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for entry in recentEntries {
                let prefix = entry.draft ? "Draft · " : ""
                let snippet = String(entry.text.prefix(54)).replacingOccurrences(of: "\n", with: " ")
                let item = submenu.addItem(withTitle: prefix + snippet + (entry.text.count > 54 ? "…" : ""),
                                           action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id
            }
            recent.submenu = submenu
        }
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings))
        add("Quit Bloodflow", #selector(quit))
    }

    private func addTranscriptSetting(to menu: NSMenu) {
        let setting = menu.addItem(withTitle: "Show Live Transcript", action: #selector(toggleTranscript), keyEquivalent: "")
        setting.state = hud.showsTranscript ? .on : .off
        setting.target = self
    }

    @objc private func toggleTranscript() { hud.showsTranscript.toggle() }

    @objc private func selectWave(_ sender: NSMenuItem) {
        guard let mode = WaveMode(rawValue: sender.title) else { return }
        hud.wave.mode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "waveMode")
    }

    @objc private func showSettings() {
        settingsWindow.show(pasteRegistered: pasteShortcut.registered,
                            refreshAppearance: { [weak self] in self?.hud.refreshAppearance() }) { [weak self] shortcuts, mode, compact in
            guard let self else { return }
            self.taps = TapDetector()
            self.shortcuts = shortcuts
            self.hud.wave.mode = mode
            self.hud.showsTranscript = !compact
            self.icon()
        }
    }

    @objc private func requestAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private func installMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return }
            if event.type == .keyDown && event.keyCode == 53 {
                self.taps = TapDetector()
                if !event.isARepeat { _ = self.handleEscape() }
                return
            }
            guard self.phase == .idle || self.phase == .listening else { return }
            let shortcut = self.phase == .idle ? self.shortcuts.start : self.shortcuts.finish
            if self.taps.matches(shortcut, type: event.type, code: event.keyCode,
                                 flags: event.modifierFlags, time: event.timestamp) {
                self.toggle()
            }
        }
    }

    @objc private func interrupted(_ notification: Notification) {
        if phase != .idle { fail("Dictation interrupted") }
    }

    @objc private func quit() {
        history.finish()
        cancel()
        NSApp.terminate(nil)
    }
    @objc private func pasteLast() {
        guard phase == .idle else { return }
        taps = TapDetector()
        guard !last.isEmpty else { hud.notice("No transcript yet"); return }
        deliverLast(to: Destination())
    }

    private func deliverLast(to destination: Destination?) {
        switch Destination.deliver(last, to: destination) {
        case .pasteSent: hud.hide()
        case .copied:
            hud.notice(AXIsProcessTrusted() ? "Transcript copied" : "Copied · Enable Accessibility to paste")
        case .copyFailed: hud.notice("Copy failed. Use Copy last transcript.")
        }
    }

    @objc private func copyLast() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last, forType: .string)
    }
    @objc private func showHistory() { historyWindow.show(history) }
    @objc private func copyRecent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let entry = history.entries.first(where: { $0.id == id }) else { return }
        NSPasteboard.general.clearContents()
        let ok = NSPasteboard.general.setString(entry.text, forType: .string)
        if phase == .idle { hud.notice(ok ? "Transcript copied" : "Copy failed") }
    }
    private func handleEscape() -> Bool {
        if phase == .idle { return hud.dismissUndo() }
        escape()
        return true
    }

    private func escape() {
        guard let recording = take, let entry = history.detach() else { cancel(); return }
        generation += 1
        let id = generation
        take = nil
        transition(.cancel)
        hud.prepareUndo()
        // A final pass already in flight can no longer paste. Wait only for the
        // decoder queue to drain before reading the take, even on rapid restart.
        capture.stop(afterDrain: { [weak self] in
            guard let self else { return }
            let saved = self.history.saveCanceled(entry, audio: recording.pcm)
            guard self.generation == id, self.phase == .idle, self.hud.undoPending else { return }
            guard saved else {
                self.hud.notice(entry.text.isEmpty ? "No audio captured" : "Draft saved in History")
                return
            }
            self.hud.offerUndo { [weak self] in
                self?.history.recover(entry.id)
                self?.showHistory()
            }
        })
    }

    @objc private func cancel() {
        take = nil
        generation += 1
        history.discard()
        capture.stop()
        transition(.cancel)
        hud.hide()
    }
    private func fail(_ message: String) {
        let recovered = history.finish()
        cancel()
        hud.notice(recovered ? "Draft available in Dictation History" : message)
    }
    private func transition(_ event: Event) {
        taps = TapDetector()
        phase = Phase(rawValue: bf_next(phase.rawValue, event.rawValue))!
        icon()
    }

    @objc private func toggle() {
        let previous = phase
        transition(.toggle)
        guard previous != phase else { return }
        switch phase {
        case .idle: cancel()
        case .starting:
            generation += 1
            let id = generation
            if Destination()?.secure == true { fail("Choose a non-password field"); return }
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: listen(id)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    DispatchQueue.main.async {
                        guard id == self.generation else { return }
                        if granted { self.listen(id) }
                        else { self.fail("Allow microphone access in Settings") }
                    }
                }
            default: fail("Allow microphone access in Settings")
            }
        case .finishing:
            let id = generation
            let destination = Destination()
            hud.finishing()
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self, self.phase == .finishing, self.generation == id else { return }
                self.fail("Recognition timed out")
                // A stuck decoder must not block the next session on its queue.
                self.capture = Capture()
            }
            capture.stop(finish: { result in
                guard id == self.generation else { return }
                self.take = nil
                self.transition(.delivered)
                switch result {
                case .success(let text):
                    guard !text.isEmpty else { self.fail("No speech detected"); return }
                    self.history.finish(text)
                    self.deliverLast(to: destination)
                case .failure(let error): self.fail(error.localizedDescription)
                }
            })
        case .listening: break
        }
    }

    private func listen(_ id: Int) {
        do {
            let recording = AudioTake()
            try capture.start(take: recording, update: { [weak self] level, text in
                guard let self, id == self.generation, self.phase == .listening else { return }
                self.hud.wave.append(level)
                self.history.checkpoint(text)
                if !text.isEmpty { self.hud.label.stringValue = text.replacingOccurrences(of: "\n", with: " ") }
            }, fail: { [weak self] error in
                guard let self, id == self.generation, self.phase == .listening else { return }
                self.fail(error.localizedDescription)
            })
            take = recording
            history.begin()
            transition(.ready)
            hud.show("Listening…", recording: true)
        } catch { fail(error.localizedDescription) }
    }
}
