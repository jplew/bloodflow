import SwiftUI

private let red = Color(red: 1, green: 0.33, blue: 0.38)

struct HistoryView: View {
    @ObservedObject var history: History
    @State private var query = ""
    @State private var copied: String?
    @State private var pendingDelete: Dictation?
    @State private var confirming = false
    @State private var copyFailed = false

    private var results: [Dictation] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty ? history.entries : history.entries.filter { $0.text.localizedStandardContains(search) }
    }

    private func dateLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .long, time: .omitted)
    }

    private func row(_ item: Dictation) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.date, style: .time).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                if item.draft && !item.canceled {
                    Text("Draft").font(.caption.bold()).foregroundStyle(red)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(red.opacity(0.12), in: Capsule())
                        .help("Recovered from an interrupted dictation. Text may be incomplete.")
                }
            }.frame(width: 86, alignment: .leading)
            if item.canceled {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Dictation canceled").foregroundStyle(.secondary)
                    if let error = history.recoveryErrors[item.id] {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        if !item.text.isEmpty { Text(item.text).textSelection(.enabled) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if history.recovering.contains(item.id) {
                    ProgressView().controlSize(.small)
                    Text("Recovering…").foregroundStyle(.secondary)
                } else {
                    Button { history.recover(item.id) } label: {
                        Text("Recover").underline().foregroundStyle(red)
                    }.help("Transcribe this recording on your Mac")
                }
            } else {
                Text(item.text).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(item.text, forType: .string) {
                        copied = item.id
                    } else { copyFailed = true }
                } label: {
                    Image(systemName: copied == item.id ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied == item.id ? red : .white.opacity(0.8))
                        .frame(width: 24, height: 22)
                }.help("Copy transcript").accessibilityLabel("Copy transcript")
            }
            Button {
                pendingDelete = item
                confirming = true
            } label: {
                Image(systemName: "trash").frame(width: 20, height: 22).foregroundStyle(.secondary)
            }.help("Delete transcript").accessibilityLabel("Delete transcript")
        }
        .buttonStyle(.plain)
        .padding(16)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.08)))
    }

    var body: some View {
        let items = results
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "drop.fill").font(.system(size: 26)).foregroundStyle(red.gradient)
                Text("Dictations").font(.system(size: 26, weight: .semibold, design: .rounded))
                Spacer()
                Label("On this Mac", systemImage: "lock").foregroundStyle(.secondary)
                Button("Clear history…") {
                    pendingDelete = nil
                    confirming = true
                }.disabled(history.entries.isEmpty)
            }.padding(.top, 4)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search dictations", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).help("Clear search")
                }
            }.padding(10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            if let warning = history.warning { Text(warning).foregroundStyle(red) }
            if items.isEmpty {
                ContentUnavailableView(history.entries.isEmpty ? "No dictations yet" : "No matches",
                                       systemImage: history.entries.isEmpty ? "waveform" : "magnifyingglass",
                                       description: Text(history.entries.isEmpty
                                        ? "Your first dictation will appear here." : "Try another word or phrase."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(items.indices, id: \.self) { index in
                            if index == 0 || !Calendar.current.isDate(items[index].date, inSameDayAs: items[index - 1].date) {
                                Text(dateLabel(items[index].date)).font(.headline).foregroundStyle(.secondary)
                                    .padding(.top, index == 0 ? 0 : 12).padding(.bottom, 3)
                            }
                            row(items[index]).id(items[index].id)
                        }
                    }.padding(.horizontal, 1)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 590, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.075))
        .preferredColorScheme(.dark)
        .tint(red)
        .task(id: copied) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = nil }
        }
        .alert(pendingDelete == nil ? "Delete all saved dictations?" : "Delete this dictation?",
               isPresented: $confirming) {
            Button("Delete", role: .destructive) { history.remove(pendingDelete?.id); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { Text("Saved audio for deleted dictations will also be removed. This can’t be undone.") }
        .alert("Could not copy transcript", isPresented: $copyFailed) { Button("OK") {} }
    }
}

final class HistoryWindow {
    private var window: NSWindow?
    func show(_ history: History) {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 570),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                 backing: .buffered, defer: false)
            panel.title = "Bloodflow"
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.isReleasedWhenClosed = false
            panel.center()
            panel.setFrameAutosaveName("BloodflowHistory")
            window = panel
        }
        window?.contentView = NSHostingView(rootView: HistoryView(history: history))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
