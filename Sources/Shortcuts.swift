import AppKit

struct Shortcut: Hashable {
    enum Key: UInt16, CaseIterable {
        case fn = 63, rightOption = 61, leftOption = 58, rightControl = 62, leftControl = 59,
             rightCommand = 54, leftCommand = 55

        var info: (name: String, flag: NSEvent.ModifierFlags) {
            switch self {
            case .fn: return ("fn", .function)
            case .rightOption: return ("Right Option", .option)
            case .leftOption: return ("Left Option", .option)
            case .rightControl: return ("Right Control", .control)
            case .leftControl: return ("Left Control", .control)
            case .rightCommand: return ("Right Command", .command)
            case .leftCommand: return ("Left Command", .command)
            }
        }
    }

    let key: Key
    let single: Bool
    var title: String { (single ? "Tap " : "Double-tap ") + key.info.name }
    var id: String { "\(key.rawValue)-\(single ? 1 : 2)" }
    static let choices = Key.allCases.flatMap { key in
        [Shortcut(key: key, single: true), Shortcut(key: key, single: false)]
    }
}

struct Shortcuts: Equatable {
    var start = Shortcut(key: .fn, single: false)
    var finish = Shortcut(key: .fn, single: true)

    static func load(from defaults: UserDefaults = .standard) -> Self {
        var settings = Self()
        let saved = defaults.stringArray(forKey: "dictationShortcuts") ?? []
        if saved.count == 2 {
            settings.start = Shortcut.choices.first { $0.id == saved[0] } ?? settings.start
            settings.finish = Shortcut.choices.first { $0.id == saved[1] } ?? settings.finish
        }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set([start.id, finish.id], forKey: "dictationShortcuts")
    }

}

struct TapDetector {
    private var gesture = core_Gesture()

    mutating func matches(_ shortcut: Shortcut, type: NSEvent.EventType, code: UInt16,
                          flags: NSEvent.ModifierFlags, time: TimeInterval) -> Bool {
        let modifiers = flags.intersection([.function, .command, .control, .option, .shift])
        let flag = shortcut.key.info.flag
        guard type == .flagsChanged, code == shortcut.key.rawValue,
              modifiers.isEmpty || modifiers == flag else {
            gesture = core_Gesture()
            return false
        }
        return bf_tap(&gesture, modifiers.isEmpty ? 0 : 1, Int64(time * 1000), shortcut.single)
    }
}
