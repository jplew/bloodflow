import AppKit

private let coral = NSColor(srgbRed: 1, green: 0.34, blue: 0.38, alpha: 1)

enum WaveMode: String, CaseIterable {
    case chronological = "Scrolling"
    case centered = "Center Out"
}

// Track the audio envelope in seconds, independent of display refresh rate.
// A short attack preserves syllables, a longer release softens between them.
struct WaveMotion {
    static let radius = 7
    private var samples: [(time: Double, level: CGFloat)] = []
    private var lastInput = -Double.infinity
    private var input: CGFloat = 0
    private var envelope: CGFloat = 0
    private var smooth: CGFloat = 0
    private(set) var levels = Array(repeating: CGFloat.zero, count: radius * 2 + 1)

    mutating func append(_ level: CGFloat, at time: Double) {
        input = min(1, max(0, (level - 0.08) * 1.65))
        lastInput = time
    }

    mutating func advance(at now: Double, mode: WaveMode) {
        let dt = max(0, now - (samples.last?.time ?? now))
        let target = now - lastInput < 0.085 ? input : 0
        let tau = target > envelope ? 0.032 : 0.095
        envelope += (target - envelope) * (1 - exp(-dt / tau))
        smooth += (envelope - smooth) * (1 - exp(-dt / 0.035))
        if smooth < 0.001 && target == 0 { smooth = 0; envelope = 0 }
        samples.append((now, smooth))
        samples.removeAll { now - $0.time > 1.1 }

        var cursor = samples.count - 1
        for age in 0...Self.radius * (mode == .centered ? 1 : 2) {
            let time = now - Double(age) * 0.06
            while cursor > 0 && samples[cursor - 1].time >= time { cursor -= 1 }
            let next = samples[cursor]
            var value = next.time > time ? 0 : next.level
            if cursor > 0 {
                let prev = samples[cursor - 1]
                let fraction = (time - prev.time) / max(0.00001, next.time - prev.time)
                value = prev.level + (next.level - prev.level) * fraction
            }
            switch mode {
            case .chronological:
                levels[levels.count - 1 - age] = value
            case .centered:
                let height = value * (1 - 0.048 * CGFloat(age))
                levels[Self.radius - age] = height
                levels[Self.radius + age] = height
            }
        }
    }
}

final class Wave: NSView {
    var toggleTranscript: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { toggleTranscript?() }
    }
    override func resetCursorRects() {
        if toggleTranscript != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    private let radius = WaveMotion.radius
    private var motion = WaveMotion()
    private var clock: CADisplayLink?
    var mode = WaveMode(rawValue: UserDefaults.standard.string(forKey: "waveMode") ?? "") ?? .chronological
    private let ink = NSGradient(starting: NSColor(srgbRed: 1, green: 0.39, blue: 0.39, alpha: 1),
                                 ending: NSColor(srgbRed: 0.83, green: 0.025, blue: 0.15, alpha: 1))!

    func reset(recording: Bool) {
        stop()
        motion = WaveMotion()
        needsDisplay = true
        guard recording else { return }
        let clock = displayLink(target: self, selector: #selector(frameTick(_:)))
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    func stop() {
        clock?.invalidate()
        clock = nil
    }

    func append(_ level: CGFloat, at time: Double = CACurrentMediaTime()) {
        motion.append(level, at: time)
    }

    @objc private func frameTick(_ link: CADisplayLink) {
        advance(at: link.targetTimestamp)
    }

    func advance(at time: Double) {
        let previous = motion.levels
        motion.advance(at: time, mode: mode)
        if motion.levels != previous { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let pitch = bounds.width / CGFloat(2 * radius + 1)
        for offset in -radius...radius {
            let strength = motion.levels[offset + radius]
            let x = bounds.midX + CGFloat(offset) * pitch
            let r = 1.8 + 2.55 * sqrt(strength)
            let base = bounds.midY - r - 10 * strength
            let h = 2 * r + 24 * strength
            let tip = base + h
            let belly = base + r
            let path = NSBezierPath()
            path.move(to: NSPoint(x: x, y: tip))
            // Round at rest, narrowing to a soft point as the drop stretches.
            let shoulder = r * (0.55 - 0.44 * strength)
            for sign: CGFloat in [1, -1] {
                let side = x + sign * r
                let upper = NSPoint(x: x + sign * shoulder, y: tip)
                let outer = NSPoint(x: side, y: belly + r * 0.55 + 3 * strength)
                let lower = NSPoint(x: side, y: belly - r * 0.55)
                let inner = NSPoint(x: x + sign * r * 0.55, y: base)
                let edge = NSPoint(x: side, y: belly)
                if sign > 0 {
                    path.curve(to: edge, controlPoint1: upper, controlPoint2: outer)
                    path.curve(to: NSPoint(x: x, y: base), controlPoint1: lower, controlPoint2: inner)
                } else {
                    path.curve(to: edge, controlPoint1: inner, controlPoint2: lower)
                    path.curve(to: NSPoint(x: x, y: tip), controlPoint1: outer, controlPoint2: upper)
                }
            }
            ink.draw(in: path, angle: -90)
            NSColor.white.withAlphaComponent(0.44 * strength).setStroke()
            let glint = NSBezierPath()
            glint.appendArc(withCenter: NSPoint(x: x, y: belly), radius: r * 0.62,
                            startAngle: 140, endAngle: 198)
            glint.lineWidth = 1.1
            glint.lineCapStyle = .round
            glint.stroke()
        }
    }
}

// Keyframes are prepared once. Only the outline deforms, so type stays crisp.
enum Entrance {
    static let duration = 0.46
    static let rest = CGRect(x: 0, y: 0, width: 348, height: 84)
    static let frames = (0...30).map { Double($0) / 30 * duration }

    static func lift(_ t: Double) -> Double {
        t >= duration ? 0 : -13 * exp(-11.5 * t) * cos(26 * t)
    }

    static func outline(_ t: Double) -> CGPath {
        let decay = t >= duration ? 0 : exp(-11 * t)
        let stretch = -12 * decay * cos(27 * t)
        let spread = -23 * exp(-34 * t) - 9 * decay * sin(27 * t)
        let ripple = 4.2 * decay * sin(34 * t)
        let bounds = rest.insetBy(dx: t >= duration ? 0 : -spread, dy: -stretch)
        let l = bounds.minX, r = bounds.maxX, b = bounds.minY, h = bounds.maxY
        let radius = min(24.0, bounds.height / 2)
        let k = radius * 0.44
        let path = CGMutablePath()
        path.move(to: CGPoint(x: l + radius, y: b))
        path.addCurve(to: CGPoint(x: r - radius, y: b), control1: CGPoint(x: 120, y: b - ripple),
                      control2: CGPoint(x: 228, y: b + ripple))
        path.addCurve(to: CGPoint(x: r, y: b + radius), control1: CGPoint(x: r - k, y: b),
                      control2: CGPoint(x: r, y: b + k))
        path.addLine(to: CGPoint(x: r, y: h - radius))
        path.addCurve(to: CGPoint(x: r - radius, y: h), control1: CGPoint(x: r, y: h - k),
                      control2: CGPoint(x: r - k, y: h))
        path.addCurve(to: CGPoint(x: l + radius, y: h), control1: CGPoint(x: 228, y: h + ripple),
                      control2: CGPoint(x: 120, y: h - ripple))
        path.addCurve(to: CGPoint(x: l, y: h - radius), control1: CGPoint(x: l + k, y: h),
                      control2: CGPoint(x: l, y: h - k))
        path.addLine(to: CGPoint(x: l, y: b + radius))
        path.addCurve(to: CGPoint(x: l + radius, y: b), control1: CGPoint(x: l, y: b + k),
                      control2: CGPoint(x: l + k, y: b))
        path.closeSubpath()
        return path
    }

    static let paths = frames.map(outline)
    static let compactSize = CGSize(width: 196, height: 50)
    static let compactPaths = paths.map { path -> CGPath in
        var scale = CGAffineTransform(scaleX: compactSize.width / rest.width,
                                      y: compactSize.height / rest.height)
        return path.copy(using: &scale)!
    }
    static let offsets = frames.map(lift)
}

enum HUDStyle: String, CaseIterable {
    case black = "Black"
    case glass = "Liquid Glass"
    var opacityKey: String { self == .glass ? "glassOpacity" : "blackOpacity" }
    var initialOpacity: Double { self == .glass ? 0.68 : 0.97 }
}

final class HUD {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 368, height: 112),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let surface = NSView(frame: NSRect(x: 10, y: 14, width: 348, height: 84))
    private let backdrop = CAShapeLayer()
    private let glassHost = NSView()
    private let glassMask = CAShapeLayer()
    private let glass: NSView = {
        if #available(macOS 26, *) {
            let view = NSGlassEffectView()
            view.style = .clear
            view.cornerRadius = 24
            view.contentView = NSView()
            return view
        }
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }()

    var style: HUDStyle { HUDStyle(rawValue: defaults.string(forKey: "hudStyle") ?? "") ?? .glass }
    var backgroundOpacity: Double {
        let value = defaults.object(forKey: style.opacityKey) as? Double ?? style.initialOpacity
        return min(1, max(0, value))
    }
    var breathing: Bool { backdrop.animation(forKey: "breath") != nil }

    private let undo = NSButton()
    private(set) var undoPending = false
    private var undoAction: (() -> Void)?
    let wave = Wave(frame: NSRect(x: 76.5, y: 35, width: 195, height: 40))
    let label = NSTextField(labelWithString: "")
    private let cancel = NSButton()
    private let done = NSButton()
    private var listening = false
    private let defaults: UserDefaults
    var showsTranscript: Bool {
        get { !defaults.bool(forKey: "compactHUD") }
        set {
            defaults.set(!newValue, forKey: "compactHUD")
            if listening {
                resetEntrance()
                layoutHUD()
            }
        }
    }
    private var compact: Bool { listening && !showsTranscript }
    private var dismissal: DispatchWorkItem?
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        panel.isOpaque = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView!.wantsLayer = true
        let view = surface
        view.wantsLayer = true
        glassHost.wantsLayer = true
        glassHost.layer?.mask = glassMask
        glass.appearance = NSAppearance(named: .darkAqua)
        glassHost.addSubview(glass)
        panel.contentView!.addSubview(glassHost)
        panel.contentView!.addSubview(view)
        backdrop.frame = view.bounds
        backdrop.contentsScale = panel.backingScaleFactor
        glassMask.contentsScale = panel.backingScaleFactor
        backdrop.path = Entrance.paths.last
        view.layer?.insertSublayer(backdrop, at: 0)
        undo.frame = NSRect(x: 124, y: 38, width: 100, height: 34)
        undo.isBordered = false
        undo.attributedTitle = NSAttributedString(string: "↶  Undo", attributes: [
            .foregroundColor: coral, .font: NSFont.systemFont(ofSize: 15, weight: .semibold)
        ])
        undo.setAccessibilityLabel("Recover canceled dictation")
        undo.target = self
        undo.action = #selector(restore)
        undo.isHidden = true
        view.addSubview(undo)
        view.addSubview(wave)
        label.frame = NSRect(x: 16, y: 12, width: 316, height: 19)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingHead
        label.maximumNumberOfLines = 1
        label.wantsLayer = true
        label.layer?.shadowOffset = CGSize(width: 0, height: -1)
        label.layer?.shadowRadius = 2
        label.layer?.shadowOpacity = 0.9
        view.addSubview(label)
        for button in [cancel, done] {
            let finish = button === done
            button.frame = NSRect(x: finish ? 299 : 15, y: 39, width: 34, height: 34)
            button.title = ""
            button.toolTip = finish ? "Finish and paste" : "Discard recording"
            button.image = NSImage(systemSymbolName: finish ? "checkmark" : "xmark",
                                   accessibilityDescription: button.toolTip)
            button.contentTintColor = .white
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 17
            button.layer?.backgroundColor = (finish ? coral : NSColor(white: 0.23, alpha: 1)).cgColor
            button.target = self
            button.action = finish ? #selector(complete) : #selector(discard)
            view.addSubview(button)
        }
    }
    @objc private func complete() { onDone?() }
    @objc private func discard() { onCancel?() }

    @objc private func restore() {
        let action = undoAction
        hide()
        action?()
    }

    func refreshAppearance() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let material = style == .glass && !reduce
        let opacity = reduce ? 1 : backgroundOpacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassHost.isHidden = !material || opacity == 0
        glass.alphaValue = opacity
        backdrop.fillColor = NSColor(white: 0.075, alpha: opacity * (material ? 0.55 : 1)).cgColor
        backdrop.strokeColor = NSColor(white: 1, alpha: material ? 0.4 : 0.23).cgColor

        let animate = listening && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && (defaults.object(forKey: "breathingEdge") as? Bool ?? true)
        if animate && !breathing {
            // One long inhale and exhale. Only the rim changes, never the type.
            let color = CABasicAnimation(keyPath: "strokeColor")
            color.fromValue = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.20).cgColor
            color.toValue = NSColor(srgbRed: 1, green: 0.67, blue: 0.71, alpha: 0.84).cgColor
            let width = CABasicAnimation(keyPath: "lineWidth")
            width.fromValue = 0.85
            width.toValue = 1.65
            let breath = CAAnimationGroup()
            breath.duration = 2.1
            color.duration = breath.duration
            width.duration = breath.duration
            breath.animations = [color, width]
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breath.autoreverses = true
            breath.repeatCount = .infinity
            backdrop.add(breath, forKey: "breath")
        } else if !animate {
            backdrop.removeAnimation(forKey: "breath")
        }
        CATransaction.commit()
    }

    private func resetEntrance() {
        surface.layer?.removeAnimation(forKey: "rise")
        surface.layer?.removeAnimation(forKey: "fade")
        backdrop.removeAnimation(forKey: "flow")
        glassHost.layer?.removeAnimation(forKey: "rise")
        glassHost.layer?.removeAnimation(forKey: "fade")
        glassMask.removeAnimation(forKey: "flow")
    }

    private func animateEntrance() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.095
        surface.layer?.add(fade, forKey: "fade")
        glassHost.layer?.add(fade, forKey: "fade")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let rise = CAKeyframeAnimation(keyPath: "transform.translation.y")
        rise.values = Entrance.offsets
        rise.duration = Entrance.duration
        surface.layer?.add(rise, forKey: "rise")
        glassHost.layer?.add(rise, forKey: "rise")
        let flow = CAKeyframeAnimation(keyPath: "path")
        flow.values = compact ? Entrance.compactPaths : Entrance.paths
        flow.duration = Entrance.duration
        backdrop.add(flow, forKey: "flow")
        glassMask.add(flow, forKey: "flow")
    }

    private func layoutHUD() {
        let small = compact
        let size = small ? Entrance.compactSize : Entrance.rest.size
        let old = panel.frame
        let width = size.width + 20
        let origin = NSPoint(x: old.midX - width / 2, y: old.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: size.height + 28)), display: false)
        surface.frame = NSRect(origin: NSPoint(x: 10, y: 14), size: size)
        backdrop.frame = surface.bounds
        backdrop.path = (small ? Entrance.compactPaths : Entrance.paths).last
        glassHost.frame = surface.frame
        glass.frame = glassHost.bounds
        if #available(macOS 26, *) { (glass as? NSGlassEffectView)?.cornerRadius = small ? 15 : 24 }
        glassMask.frame = glassHost.bounds
        glassMask.path = backdrop.path
        refreshAppearance()
        wave.frame = small ? NSRect(x: 15.5, y: 4, width: 165, height: 40)
                           : NSRect(x: 76.5, y: 35, width: 195, height: 40)
        label.isHidden = small
        cancel.isHidden = !listening || small
        done.isHidden = !listening || small
        wave.toggleTranscript = nil
        if listening {
            wave.toggleTranscript = { [weak self] in self?.showsTranscript.toggle() }
        }
        wave.toolTip = listening ? (small ? "Show live transcript" : "Hide live transcript") + " · Right-click for waveform settings" : nil
        CATransaction.commit()
        panel.invalidateCursorRects(for: wave)
        panel.invalidateShadow()
    }

    func show(_ text: String, recording: Bool = false) {
        dismissal?.cancel()
        resetEntrance()
        undoPending = false
        undoAction = nil
        undo.isHidden = true
        wave.isHidden = false
        label.stringValue = text
        label.font = .systemFont(ofSize: recording ? 13 : 12, weight: .medium)
        listening = recording
        layoutHUD()
        wave.reset(recording: recording)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? .main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 22))
        }
        if recording { animateEntrance() }
        panel.orderFrontRegardless()
    }
    func finishing() {
        listening = false
        backdrop.removeAnimation(forKey: "breath")
        wave.toggleTranscript = nil
        wave.stop()
        cancel.isHidden = true
        done.isHidden = true
        if label.stringValue == "Listening…" { label.stringValue = "Finishing…" }
    }
    // Cancellation may still be draining queued audio when Esc is pressed again.
    func prepareUndo() {
        hide()
        undoPending = true
    }

    func dismissUndo() -> Bool {
        guard undoPending || undoAction != nil else { return false }
        hide()
        return true
    }

    func offerUndo(_ action: @escaping () -> Void) {
        notice("Dictation canceled · Saved in History", seconds: 6)
        wave.isHidden = true
        undo.isHidden = false
        undoAction = action
    }
    func notice(_ text: String, seconds: Double = 3) {
        show(text)
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    func hide() {
        listening = false
        backdrop.removeAnimation(forKey: "breath")
        dismissal?.cancel()
        wave.stop()
        panel.orderOut(nil)
        undoPending = false
        undoAction = nil
        resetEntrance()
        label.stringValue = ""
    }
}
