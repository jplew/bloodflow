import AppKit
import AVFoundation

let suite = "BloodflowTests-" + UUID().uuidString
let preferences = UserDefaults(suiteName: suite)!
let shortcuts = Shortcuts.load(from: preferences)
precondition(shortcuts == Shortcuts())
var taps = TapDetector()
func press(_ shortcut: Shortcut, _ code: UInt16, _ flag: NSEvent.ModifierFlags, _ ms: Int) -> Bool {
    taps.matches(shortcut, type: .flagsChanged, code: code, flags: flag, time: Double(ms) / 1000)
}
precondition(!press(shortcuts.start, 63, .function, 1000))
precondition(!press(shortcuts.start, 63, [], 1060))
precondition(!press(shortcuts.start, 63, .function, 1150))
precondition(press(shortcuts.start, 63, [], 1220))
precondition(!press(shortcuts.finish, 63, .function, 1500))
precondition(!taps.matches(shortcuts.finish, type: .keyDown, code: 123, flags: .function, time: 1.53))
precondition(!press(shortcuts.finish, 63, [], 1570))
precondition(!press(shortcuts.finish, 63, .function, 1800))
precondition(press(shortcuts.finish, 63, [], 1860))
var session = core_Session()
precondition(bf_dispatch(&session, Int32(core_Event_Toggle), 0) == core_Action_Authorize)
precondition(session.ticket == 1 && session.phase == core_Phase_Starting && blood_last_trap_code() == 0)

for start in Shortcut.choices {
    let custom = Shortcuts(start: start, finish: shortcuts.start)
    custom.save(to: preferences)
    precondition(Shortcuts.load(from: preferences) == custom)
    taps = TapDetector()
    precondition(!press(start, start.key.rawValue, [start.key.info.flag, .shift], 2000))
    precondition(!press(start, start.key.rawValue, [], 2050))
    precondition(!press(start, start.key.rawValue, start.key.info.flag, 2100))
    precondition(press(start, start.key.rawValue, [], 2150) == start.single)
    precondition(!press(start, start.key.rawValue, start.key.info.flag, 2200))
    precondition(press(start, start.key.rawValue, [], 2250))
}
preferences.removePersistentDomain(forName: suite)
print("Passed default shortcuts, modifier chords and saved choices")

var t = Transcript()
try t.apply(#"[{"type":"partial","open":[{"text":"I"}],"tail":[{"text":"like"}]}]"#)
precondition(t.preview == "I like" && t.final.isEmpty)
try t.apply(#"[{"type":"commit","words":[{"text":"I"},{"text":"love"}]},{"type":"partial","tail":[{"text":"this."}]}]"#)
precondition(t.preview == "I love this." && t.final == "I love")
try t.apply(#"[{"type":"commit","words":[{"text":"that"},{"text":"!","join":true}]}]"#)
precondition(t.final == "I love that!")
try t.apply(#"[{"type":"replace","words":[{"text":"First."},{"text":"\n\nSecond."}]}]"#)
precondition(t.preview == "First.\n\nSecond.")

// Check buffer growth, revision boundaries and invalid event handling over the ABI.
var long = Transcript()
let fragment = String(repeating: "café ", count: 300)
try long.apply(#"[{"type":"commit","words":[{"text":"\#(fragment)"}]}]"#)
try long.apply(#"[{"type":"partial","tail":[{"text":"next"}]}]"#)
precondition(long.preview == fragment + "next")
do {
    try long.apply("[")
    preconditionFailure("expected malformed batch to fail")
} catch is Failure {}
precondition(long.preview == fragment + "next" && long.final == String(fragment.dropLast()))
try long.apply(#"[{"type":"commit","words":[{"text":"final"}]}]"#)
precondition(long.final == fragment + "final" && blood_last_trap_code() == 0)

let app = NSApplication.shared
let hud = HUD(defaults: preferences)
for mode in WaveMode.allCases {
    hud.wave.mode = mode
    hud.show("Please send the meeting notes tomorrow morning.", recording: true)
    var motion = WaveMotion()
    for n in 0..<90 {
        let time = Double(n) / 60
        if n % 3 == 0 {
            let level = abs(cos(CGFloat(n) * 0.13)) * 0.66
            hud.wave.append(level, at: time)
            motion.append(level, at: time)
        }
        hud.wave.advance(at: time)
        motion.advance(at: time, mode: mode)
        precondition(motion.levels.allSatisfy { (0...1).contains($0) })
    }
    precondition(motion.levels.elementsEqual(motion.levels.reversed()) == (mode == .centered))
    let panel = hud.wave.window!
    precondition(!panel.isKeyWindow)
    let view = panel.contentView!
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let path = mode == .centered ? ".build/center.png" : ".build/hud.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    hud.hide()
}
for fps in [60, 120] {
    var motion = WaveMotion()
    motion.append(1, at: 0)
    for frame in 0...fps * 2 {
        let previous = motion.levels
        motion.advance(at: Double(frame) / Double(fps), mode: .chronological)
        precondition(zip(previous, motion.levels).allSatisfy { abs($0 - $1) < 0.21 })
        if frame == fps / 10 { precondition(motion.levels.last! > 0.7 && motion.levels[0] == 0) }
        if frame == fps * 9 / 10 { precondition(motion.levels[0] > 0.5 && motion.levels.last! < 0.01) }
    }
    precondition(motion.levels.allSatisfy { $0 < 0.001 })
}
print("Passed Swift/Blood bridge, transcript and panel checks")

let clipboard = NSPasteboard.withUniqueName()
clipboard.setString("Previous", forType: .string)
precondition(Destination.deliver("New words", to: nil, board: clipboard) == .copied)
precondition(clipboard.string(forType: .string) == "New words")
clipboard.releaseGlobally()
print("Passed clipboard fallback")

let folder = FileManager.default.temporaryDirectory.appending(path: "Bloodflow-\(UUID())")
defer { try? FileManager.default.removeItem(at: folder) }
let history = History(folder: folder)
precondition(history.warning == nil)
history.begin()
history.checkpoint("Live words")
let reopened = History(folder: folder)
precondition(reopened.entries.first?.draft == true && reopened.entries.first?.text == "Live words")
history.checkpoint("More live words")
history.finish("Finished! 🍌")
let final = History(folder: folder).entries
precondition(final.count == 1 && !final[0].draft && final[0].text == "Finished! 🍌")
history.begin()
history.checkpoint("Don't keep me")
history.discard()
precondition(History(folder: folder).entries == final)
history.begin()
history.checkpoint("Recover me")
precondition(history.finish())
precondition(history.entries.count == 2 && history.entries.first?.draft == true)
history.remove(final[0].id)
precondition(History(folder: folder).entries.count == 1)
history.begin()
history.checkpoint("Still dictating")
history.remove(nil)
precondition(History(folder: folder).entries.first?.text == "Still dictating")
history.discard()
precondition(History(folder: folder).entries.isEmpty)
print("Passed recovery, final replacement, cancellation and history deletion")

let assets = URL(fileURLWithPath: ".build/Bloodflow.app/Contents/Resources")
let file = try AVAudioFile(forReading: URL(fileURLWithPath: ".build/test.wav"))
let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024)!
let take = AudioTake()
let recognition = try Stream(Model(resources: assets), format: file.processingFormat, take: take)
while file.framePosition < file.length {
    try file.read(into: buffer)
    _ = try recognition.push(buffer)
}
_ = try recognition.push(nil)
precondition(take.pcm.count > 150000)
history.begin()
history.checkpoint("This partial must be replaced from the saved audio.")
let canceled = history.detach()!
precondition(history.saveCanceled(canceled, audio: take.pcm))
let rebooted = History(folder: folder)
precondition(rebooted.entries.first?.canceled == true)
precondition(rebooted.audio(for: canceled.id) == take.pcm)
func waitForRecovery(_ id: String) {
    let limit = Date().addingTimeInterval(30)
    while rebooted.recovering.contains(id) && Date() < limit {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    precondition(!rebooted.recovering.contains(id))
}
let changeCount = NSPasteboard.general.changeCount
rebooted.recover(canceled.id, resources: folder)
waitForRecovery(canceled.id)
precondition(rebooted.recoveryErrors[canceled.id] != nil && rebooted.audio(for: canceled.id) != nil)
rebooted.recover(canceled.id, resources: assets)
waitForRecovery(canceled.id)
let recovered = History(folder: folder)
let words = recovered.entries[0]
precondition(!words.canceled && !words.draft && words.text.contains("fox") && words.text.contains("meeting"))
precondition(recovered.audio(for: canceled.id) == nil && recovered.entries.count == 1)
precondition(NSPasteboard.general.changeCount == changeCount)
rebooted.begin()
let short = rebooted.detach()!
precondition(rebooted.saveCanceled(short, audio: take.pcm))
rebooted.recover(short.id, resources: assets)
rebooted.remove(short.id)
waitForRecovery(short.id)
precondition(rebooted.audio(for: short.id) == nil && rebooted.entries == [words])
rebooted.begin()
let cleared = rebooted.detach()!
precondition(rebooted.saveCanceled(cleared, audio: take.pcm))
rebooted.remove(nil)
precondition(History(folder: folder).audio(for: cleared.id) == nil)
print("Passed interrupted audio persistence, retry, local recognition, clipboard isolation and deletion")

precondition(Entrance.lift(0.11) > 2 && Entrance.lift(0.23) < 0)
precondition(Entrance.lift(Entrance.duration) == 0)
precondition(Entrance.paths.last!.boundingBoxOfPath == Entrance.rest)
hud.show("Listening…", recording: true)
hud.hide()
var undoPressed = false
hud.offerUndo { undoPressed = true }
let button = hud.wave.superview!.subviews.compactMap { $0 as? NSButton }.first { !$0.isHidden }!
button.performClick(nil)
precondition(undoPressed && hud.wave.window?.isVisible == false)
hud.prepareUndo()
precondition(hud.dismissUndo() && !hud.undoPending)
precondition(!hud.dismissUndo())
hud.prepareUndo()
hud.offerUndo { preconditionFailure("Dismissal must not recover") }
precondition(hud.dismissUndo() && hud.wave.window?.isVisible == false)
precondition(!hud.dismissUndo())
print("Passed entrance, Undo and both timings of second Esc")

hud.show("Transcript remains live", recording: true)
hud.wave.toggleTranscript?()
precondition(hud.label.isHidden && !hud.showsTranscript)
precondition(hud.wave.superview!.frame.size == Entrance.compactSize)
precondition(!HUD(defaults: preferences).showsTranscript)
hud.wave.toggleTranscript?()
precondition(!hud.label.isHidden && hud.label.stringValue == "Transcript remains live")
hud.hide()
preferences.removePersistentDomain(forName: suite)
print("Passed compact and expanded HUD switching")
preferences.set("Liquid Glass", forKey: "hudStyle")
preferences.set(0.4, forKey: "glassOpacity")
hud.show("Listening…", recording: true)
precondition(hud.style == .glass && hud.backgroundOpacity == 0.4)
precondition(hud.breathing == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
preferences.set(false, forKey: "breathingEdge")
hud.refreshAppearance()
precondition(!hud.breathing)
preferences.set("Black", forKey: "hudStyle")
preferences.set(0.85, forKey: "blackOpacity")
preferences.set(true, forKey: "breathingEdge")
hud.refreshAppearance()
precondition(hud.style == .black && hud.backgroundOpacity == 0.85)
precondition(hud.label.alphaValue == 1 && hud.wave.alphaValue == 1)
hud.finishing()
precondition(!hud.breathing)
hud.hide()
preferences.removePersistentDomain(forName: suite)
print("Passed HUD style, independent opacity and recording-only edge checks")
