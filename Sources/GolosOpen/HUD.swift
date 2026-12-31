import Cocoa

// Adapted from the original Golos HUD and selectable modifier hotkeys.
struct HotKey { let id: String; let title: String; let short: String; let keyCode: UInt16; let mask: UInt }
let hotKeys: [HotKey] = [
    HotKey(id: "lctrl",  title: "Левый Control",  short: "левый Ctrl",    keyCode: 59, mask: 0x00000001),
    HotKey(id: "rctrl",  title: "Правый Control", short: "правый Ctrl",   keyCode: 62, mask: 0x00002000),
    HotKey(id: "lopt",   title: "Левый Option",   short: "левый Option",  keyCode: 58, mask: 0x00000020),
    HotKey(id: "ropt",   title: "Правый Option",  short: "правый Option", keyCode: 61, mask: 0x00000040),
    HotKey(id: "rcmd",   title: "Правый Command", short: "правый Cmd",    keyCode: 54, mask: 0x00000010),
    HotKey(id: "rshift", title: "Правый Shift",   short: "правый Shift",  keyCode: 60, mask: 0x00000004),
]

final class LevelView: NSView {
    var levels: [CGFloat] = Array(repeating: 0, count: 9)
    var processing = false
    var phase: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        let n = levels.count
        let w: CGFloat = 3, gap: CGFloat = 3
        let total = CGFloat(n) * w + CGFloat(n - 1) * gap
        var x = (bounds.width - total) / 2
        for i in 0..<n {
            var lv = levels[i]
            if processing { lv = 0.3 + 0.25 * sin(phase - CGFloat(i) * 0.7) }
            let h = max(3, bounds.height * min(1, lv))
            let r = NSRect(x: x, y: (bounds.height - h) / 2, width: w, height: h)
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
            x += w + gap
        }
    }
}

final class HUD {
    let panel: NSPanel
    let fx: NSVisualEffectView
    let dot = NSView()
    let levelView = LevelView()
    let timeLabel = NSTextField(labelWithString: "0:00")
    let msgLabel = NSTextField(labelWithString: "")
    var anim: Timer?
    let pill = NSSize(width: 128, height: 30)

    init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: pill),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: pill))
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.appearance = NSAppearance(named: .vibrantDark)
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 15
        fx.layer?.masksToBounds = true
        fx.autoresizingMask = [.width, .height]
        panel.contentView = fx
        dot.frame = NSRect(x: 13, y: 12, width: 6, height: 6)
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.cornerRadius = 3
        fx.addSubview(dot)
        levelView.frame = NSRect(x: 25, y: 5, width: 56, height: 20)
        fx.addSubview(levelView)
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        timeLabel.textColor = NSColor.white.withAlphaComponent(0.7)
        timeLabel.frame = NSRect(x: 86, y: 8, width: 36, height: 14)
        fx.addSubview(timeLabel)
        msgLabel.font = NSFont.systemFont(ofSize: 12)
        msgLabel.textColor = NSColor.white.withAlphaComponent(0.85)
        msgLabel.isHidden = true
        fx.addSubview(msgLabel)
    }

    func place(width: CGFloat) {
        panel.setContentSize(NSSize(width: width, height: pill.height))
        if let f = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: f.midX - width / 2, y: f.minY + 60))
        }
        panel.orderFrontRegardless()
    }

    func modeWidgets(message: Bool) {
        msgLabel.isHidden = !message
        dot.isHidden = message
        levelView.isHidden = message
        timeLabel.isHidden = message
    }

    func recording(level: CGFloat, seconds: Int) {
        anim?.invalidate(); anim = nil
        modeWidgets(message: false)
        levelView.processing = false
        levelView.levels.removeFirst()
        levelView.levels.append(level)
        levelView.needsDisplay = true
        dot.layer?.opacity = 1
        timeLabel.stringValue = String(format: "%ld:%02ld", seconds / 60, seconds % 60)
        place(width: pill.width)
    }

    func processing() {
        modeWidgets(message: false)
        levelView.processing = true
        dot.layer?.opacity = 0.35
        timeLabel.stringValue = "···"
        place(width: pill.width)
        anim?.invalidate()
        anim = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            self.levelView.phase += 0.25
            self.levelView.needsDisplay = true
        }
    }

    func show(_ s: String) {
        anim?.invalidate(); anim = nil
        modeWidgets(message: true)
        msgLabel.stringValue = s
        msgLabel.sizeToFit()
        let w = min(520, msgLabel.frame.width + 28)
        msgLabel.frame = NSRect(x: 14, y: 8, width: w - 28, height: 15)
        place(width: w)
    }

    func hide() {
        anim?.invalidate(); anim = nil
        levelView.levels = Array(repeating: 0, count: levelView.levels.count)
        panel.orderOut(nil)
    }
}
