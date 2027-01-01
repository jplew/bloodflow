import AppKit

// Display a real, nonactivating panel. No event monitors, audio device or pasteboard.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let suite = "BloodflowBench-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defaults.set("Liquid Glass", forKey: "hudStyle")
defaults.set(false, forKey: "compactHUD")
let hud = HUD(defaults: defaults)
let layer = hud.wave.superview!.layer!
let samples = Int(CommandLine.arguments[1])!
let clock = CACurrentMediaTime

func measure() -> [Double] {
    let start = clock()
    hud.show("Listening…", recording: true)
    CATransaction.flush()
    let submitted = clock()
    var half: Double?
    var full: Double?
    var minimum = 1.0
    while clock() - start < 1 {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
        guard let opacity = layer.presentation()?.opacity else { continue }
        minimum = min(minimum, Double(opacity))
        if opacity >= 0.5 && half == nil { half = clock() }
        if opacity >= 0.9 { full = clock(); break }
    }
    precondition(hud.wave.window?.isKeyWindow == false)
    hud.hide()
    CATransaction.flush()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
    guard minimum < 0.5, let half, let full else { return [] }
    return [submitted, half, full].map { ($0 - start) * 1000 }
}

func report(_ title: String, _ data: [Double]) {
    let sorted = data.sorted()
    func p(_ rank: Double) -> Double { sorted[Int(ceil(rank * Double(sorted.count))) - 1] }
    print(String(format: "%@ p50 %.3f p95 %.3f n %d", title, p(0.5), p(0.95), sorted.count))
}

print("first show ms (submit, half, 90%)", measure())
let runs = (0..<samples).map { _ in autoreleasepool { measure() } }.filter { !$0.isEmpty }
guard !runs.isEmpty else { fatalError("No complete presentation samples. Run in a macOS desktop session.") }
for (i, label) in ["submit ms", "50% ms", "90% ms"].enumerated() {
    report(label, runs.map { $0[i] })
}
defaults.removePersistentDomain(forName: suite)

for mode in WaveMode.allCases {
    var checksum = 0.0
    var times = [Double]()
    for _ in 0..<21 {
        var motion = WaveMotion()
        let start = clock()
        for n in 0..<10000 {
            let now = Double(n) / 120
            if n % 4 == 0 { motion.append(CGFloat(n % 97) / 97, at: now) }
            motion.advance(at: now, mode: mode)
            checksum += Double(motion.levels[n % 15])
        }
        times.append((clock() - start) * 100000)
    }
    report(mode.rawValue + " ns/frame", times)
    print("checksum", checksum)
}
