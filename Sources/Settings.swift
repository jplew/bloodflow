import SwiftUI
import AVFoundation

struct SettingsView: View {
    @AppStorage("waveMode") private var wave = WaveMode.chronological
    @AppStorage("compactHUD") private var compact = false
    @AppStorage("hudStyle") private var style = HUDStyle.glass
    @AppStorage("glassOpacity") private var glassOpacity = HUDStyle.glass.initialOpacity
    @AppStorage("blackOpacity") private var blackOpacity = HUDStyle.black.initialOpacity
    @AppStorage("breathingEdge") private var breathing = true
    @State private var shortcuts = Shortcuts.load()
    @State private var trusted = AXIsProcessTrusted()
    @State private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    let pasteRegistered: Bool
    let refreshAppearance: () -> Void
    let onChange: (Shortcuts, WaveMode, Bool) -> Void

    private func apply() {
        shortcuts.save()
        onChange(shortcuts, wave, compact)
    }

    private func picker(_ label: String, _ selection: Binding<Shortcut>) -> some View {
        Picker(label, selection: selection) {
            ForEach(Shortcut.choices, id: \.self) { choice in
                Text(choice.title).tag(choice)
            }
        }
    }

    private func permission(_ title: String, _ pane: String, _ granted: Bool) -> some View {
        LabeledContent(title) {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            } else {
                Button("Enable…") {
                    if pane == "Microphone" && microphone == .notDetermined {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in
                            DispatchQueue.main.async { microphone = AVCaptureDevice.authorizationStatus(for: .audio) }
                        }
                    } else {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
                    }
                }
            }
        }
    }

    var body: some View {
        Form {
            Section("Recording HUD") {
                Picker("Style", selection: $style) {
                    ForEach(HUDStyle.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }.pickerStyle(.segmented)
                LabeledContent("Backdrop opacity") {
                    Slider(value: style == .glass ? $glassOpacity : $blackOpacity, in: 0...1, step: 0.01)
                        .accessibilityLabel("Backdrop opacity")
                    Text((style == .glass ? glassOpacity : blackOpacity).formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().frame(width: 46, alignment: .trailing)
                }
                Toggle("Breathing edge while listening", isOn: $breathing).toggleStyle(.switch)
                Picker("Waveform", selection: $wave) {
                    ForEach(WaveMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.segmented)
                Toggle("Show live transcript", isOn: Binding(get: { !compact }, set: { compact = !$0 }))
                    .toggleStyle(.switch)
            }
            Section {
                picker("Start dictation", $shortcuts.start)
                picker("Finish and paste", $shortcuts.finish)
                LabeledContent("Paste last transcript", value: pasteRegistered ? "⌃⌘V" : "⌃⌘V unavailable")
                LabeledContent("Cancel and keep for recovery", value: "Esc")
                Button("Restore default shortcuts") { shortcuts = Shortcuts() }
                    .disabled(shortcuts == Shortcuts())
            } header: { Text("Keyboard shortcuts") }
              footer: { Text("Tap a modifier on its own. Use × to discard a recording permanently.") }
            Section("Permissions") {
                permission("Microphone", "Microphone", microphone == .authorized)
                permission("Accessibility for automatic paste", "Accessibility", trusted)
            }
        }
        .formStyle(.grouped)
        .frame(width: 470, height: min(690, (NSScreen.main?.visibleFrame.height ?? 800) - 78))
        .preferredColorScheme(.dark)
        .tint(Color(red: 1, green: 0.33, blue: 0.38))
        .onChange(of: style) { refreshAppearance() }
        .onChange(of: glassOpacity) { refreshAppearance() }
        .onChange(of: blackOpacity) { refreshAppearance() }
        .onChange(of: breathing) { refreshAppearance() }
        .onChange(of: shortcuts) { apply() }
        .onChange(of: wave) { apply() }
        .onChange(of: compact) { apply() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
            microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        }
    }
}

final class SettingsWindow {
    private var panel: NSWindow?
    func show(pasteRegistered: Bool, refreshAppearance: @escaping () -> Void = {}, onChange: @escaping (Shortcuts, WaveMode, Bool) -> Void) {
        let view = SettingsView(pasteRegistered: pasteRegistered, refreshAppearance: refreshAppearance, onChange: onChange)
        if panel == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Bloodflow Settings"
            window.appearance = NSAppearance(named: .darkAqua)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.setContentSize(window.contentView!.fittingSize)
            window.center()
            panel = window
        } else {
            panel?.contentView = NSHostingView(rootView: view)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}
