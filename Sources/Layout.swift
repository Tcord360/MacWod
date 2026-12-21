import AppKit
import QuartzCore

/// Apple's desktop-widget grid: 165-pt cells with 15-pt gaps, anchored 20 pt from the
/// top-left of the screen's usable area. Sizes are whole cells (small 1×1, medium 2×1,
/// large 2×2, extra large 4×2, …).
enum Grid {
    static let cell: CGFloat = 165
    static let gap: CGFloat = 15
    static let pitch: CGFloat = cell + gap
    static let margin: CGFloat = 20
    static let maxCells = 4

    /// Control Center pieces use a half-size grid (75-pt cells, same 15-pt gap) that lines
    /// up exactly with the widget grid: 2 fine cells + gap = 1 widget cell.
    static let fineCell: CGFloat = 75
    static let finePitch: CGFloat = fineCell + gap
    static let maxFineCells = 8

    static func pitch(fine: Bool) -> CGFloat { fine ? finePitch : pitch }

    static let freeMax = NSSize(width: CGFloat(maxCells) * pitch - gap, height: CGFloat(maxCells) * pitch - gap)
    static func freeMin(fine: Bool) -> NSSize { fine ? NSSize(width: 44, height: 44) : NSSize(width: 110, height: 110) }

    static func screen(for r: NSRect) -> NSScreen? {
        NSScreen.screens.max(by: { area($0.frame.intersection(r)) < area($1.frame.intersection(r)) })
            .flatMap { area($0.frame.intersection(r)) > 0 ? $0 : nil } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func area(_ r: NSRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    static func size(cols: Int, rows: Int, fine: Bool = false) -> NSSize {
        let p = pitch(fine: fine)
        return NSSize(width: CGFloat(cols) * p - gap, height: CGFloat(rows) * p - gap)
    }

    /// A frame at grid position (col,row) with the given span, on the main screen.
    static func frame(col: Int, row: Int, cols: Int, rows: Int, fine: Bool = false) -> NSRect {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let s = size(cols: cols, rows: rows, fine: fine)
        let p = pitch(fine: fine)
        return NSRect(x: vf.minX + margin + CGFloat(col) * p,
                      y: vf.maxY - margin - CGFloat(row) * p - s.height,
                      width: s.width, height: s.height)
    }

    /// Nearest grid slot and whole-cell size for any frame.
    static func snap(_ f: NSRect, fine: Bool = false) -> NSRect {
        let vf = screen(for: f)?.visibleFrame ?? f
        let left = vf.minX + margin
        let top = vf.maxY - margin
        let p = pitch(fine: fine)
        let maxC = fine ? maxFineCells : maxCells

        let cols = clamp(Int(((f.width + gap) / p).rounded()), 1, maxC)
        let rows = clamp(Int(((f.height + gap) / p).rounded()), 1, maxC)
        let s = size(cols: cols, rows: rows, fine: fine)

        let maxCol = max(0, Int(floor((vf.width - 2 * margin - s.width) / p + 0.001)))
        let maxRow = max(0, Int(floor((vf.height - 2 * margin - s.height) / p + 0.001)))
        let col = clamp(Int(((f.minX - left) / p).rounded()), 0, maxCol)
        let row = clamp(Int(((top - f.maxY) / p).rounded()), 0, maxRow)

        return NSRect(x: left + CGFloat(col) * p, y: top - CGFloat(row) * p - s.height,
                      width: s.width, height: s.height)
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
}

/// Small round button used for the remove (−) and style (…) controls in edit mode.
final class EditButton: NSView {
    var action: ((EditButton) -> Void)?
    private let symbol: String
    private var pressed = false { didSet { needsDisplay = true } }

    init(symbol: String) {
        self.symbol = symbol
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
        NSColor(white: pressed ? 0.32 : 0.2, alpha: 0.92).setFill()
        circle.fill()
        NSColor(white: 1, alpha: 0.3).setStroke()
        circle.lineWidth = 1
        circle.stroke()
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let tinted = NSImage(size: img.size, flipped: false) { r in
                img.draw(in: r)
                NSColor.white.set()
                r.fill(using: .sourceAtop)
                return true
            }
            let r = NSRect(x: (bounds.width - img.size.width) / 2, y: (bounds.height - img.size.height) / 2,
                           width: img.size.width, height: img.size.height)
            tinted.draw(in: r)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { action?(self) }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// Transparent overlay shown in edit mode: drag anywhere to move, drag the
/// bottom-right handle to resize, − to remove, … to change the look.
final class DragOverlay: NSView {
    enum Mode { case move, resize }

    var onChanged: ((NSRect, Mode) -> Void)?
    var onEnded: ((NSRect, Mode) -> Void)?
    var onRemove: (() -> Void)?
    var onStyle: ((NSView) -> Void)? { didSet { styleButton.isHidden = onStyle == nil } }
    var minSize = Grid.freeMin(fine: false)

    private let removeButton = EditButton(symbol: "minus")
    private let styleButton = EditButton(symbol: "ellipsis")

    override init(frame: NSRect) {
        super.init(frame: frame)
        let small = min(frame.width, frame.height) < 100
        let b: CGFloat = small ? 20 : 24
        let inset: CGFloat = small ? 3 : 7
        removeButton.frame.size = NSSize(width: b, height: b)
        styleButton.frame.size = NSSize(width: b, height: b)
        styleButton.isHidden = true
        removeButton.frame.origin = NSPoint(x: inset, y: frame.height - inset - b)
        removeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        removeButton.action = { [weak self] _ in self?.onRemove?() }
        styleButton.frame.origin = NSPoint(x: frame.width - inset - b, y: frame.height - inset - b)
        styleButton.autoresizingMask = [.minXMargin, .minYMargin]
        styleButton.action = { [weak self] b in self?.onStyle?(b) }
        addSubview(removeButton)
        addSubview(styleButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var mode = Mode.move
    /// True while the closed hand is pushed for a move.
    private var pushedHand = false
    private var startMouse = NSPoint.zero
    private var startFrame = NSRect.zero
    private static let handle: CGFloat = 34

    private var handleRect: NSRect {
        NSRect(x: bounds.maxX - Self.handle, y: bounds.minY, width: Self.handle, height: Self.handle)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = CGFloat(AppSettings.shared.cornerRadius)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                xRadius: radius - 1.5, yRadius: radius - 1.5)
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.75).setStroke()
        path.stroke()

        // Resize grip: a short arc hugging the bottom-right corner, like Apple's.
        let r = max(10, radius)
        let center = NSPoint(x: bounds.maxX - r, y: bounds.minY + r)
        let grip = NSBezierPath()
        grip.appendArc(withCenter: center, radius: r - 5, startAngle: 288, endAngle: 342)
        grip.lineWidth = 5
        grip.lineCapStyle = .round
        NSColor.white.withAlphaComponent(0.95).setStroke()
        grip.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mode = handleRect.contains(p) ? .resize : .move
        startMouse = NSEvent.mouseLocation
        if let w = window { WindowAnimator.shared.cancel(w) }
        startFrame = window?.frame ?? .zero
        if mode == .move, !pushedHand {
            NSCursor.closedHand.push()
            pushedHand = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let m = NSEvent.mouseLocation
        let dx = m.x - startMouse.x
        let dy = m.y - startMouse.y
        var f = startFrame
        switch mode {
        case .move:
            f.origin.x += dx
            f.origin.y += dy
        case .resize:
            // Top-left stays put; bottom-right follows the mouse.
            let width = min(max(startFrame.width + dx, minSize.width), Grid.freeMax.width)
            let height = min(max(startFrame.height - dy, minSize.height), Grid.freeMax.height)
            f = NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height)
        }
        w.setFrame(f, display: true)
        onChanged?(f, mode)
    }

    override func mouseUp(with event: NSEvent) {
        // Pop only what mouseDown pushed: a mouse-up without its mouse-down (the click started
        // elsewhere) would otherwise pop someone else's cursor and leave the pointer wrong.
        if pushedHand {
            NSCursor.pop()
            pushedHand = false
        }
        if let w = window { onEnded?(w.frame, mode) }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(handleRect, cursor: .crosshair)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
}

/// The translucent "this is where it will land" outline shown while dragging on the grid.
/// Drawn as a Core Animation layer inside a transparent full-screen window (one per display),
/// so moving it is GPU-animated and re-targets smoothly from wherever it currently is.
final class GhostCanvas {
    private final class CanvasWindow: NSWindow {
        override var canBecomeKey: Bool { false }
    }

    private var canvases: [(screen: NSScreen, window: NSWindow, layer: CALayer)] = []
    private var visibleIndex: Int?

    /// Call when edit mode starts (and when displays change).
    func prepare(level: NSWindow.Level) {
        teardown()
        for screen in NSScreen.screens {
            let w = CanvasWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            w.level = NSWindow.Level(rawValue: level.rawValue - 1)   // just under the widgets
            w.setFrame(screen.frame, display: false)
            let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.wantsLayer = true
            w.contentView = v

            let l = CALayer()
            l.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
            l.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
            l.borderWidth = 1.5
            l.opacity = 0
            l.contentsScale = screen.backingScaleFactor
            v.layer?.addSublayer(l)

            w.orderFront(nil)
            canvases.append((screen, w, l))
        }
    }

    func teardown() {
        for c in canvases { c.window.orderOut(nil) }
        canvases.removeAll()
        visibleIndex = nil
    }

    func show(_ target: NSRect) {
        let center = NSPoint(x: target.midX, y: target.midY)
        guard let i = canvases.firstIndex(where: { $0.screen.frame.contains(center) })
                ?? canvases.indices.first else { return }
        if let v = visibleIndex, v != i { fade(canvases[v].layer, to: 0) }

        let c = canvases[i]
        let local = NSRect(x: target.minX - c.screen.frame.minX, y: target.minY - c.screen.frame.minY,
                           width: target.width, height: target.height)
        let radius = CGFloat(AppSettings.shared.cornerRadius)

        if visibleIndex != i || c.layer.opacity == 0 {
            // Appear in place: no growing, just a quick fade.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            c.layer.frame = local
            c.layer.cornerRadius = radius
            CATransaction.commit()
            fade(c.layer, to: 1)
        } else if c.layer.frame != local {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
            c.layer.frame = local
            c.layer.cornerRadius = radius
            CATransaction.commit()
        }
        visibleIndex = i
    }

    func hide() {
        if let v = visibleIndex, v < canvases.count { fade(canvases[v].layer, to: 0) }
        visibleIndex = nil
    }

    private func fade(_ l: CALayer, to value: Float) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        l.opacity = value
        CATransaction.commit()
    }
}

/// Smooth ease-in-out window move/resize, stepped at display rate (NSWindow's own
/// animator is driven too coarsely for this and looks choppy).
enum Easing {
    case inOut, out, `in`

    func apply(_ p: Double) -> Double {
        switch self {
        case .inOut: return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
        case .out: return 1 - pow(1 - p, 4)          // quart ease-out: fast start, long soft landing
        case .in: return p * p * p
        }
    }
}

final class WindowAnimator {
    static let shared = WindowAnimator()
    private struct Job { let window: NSWindow; let from: NSRect; let to: NSRect; let start: CFTimeInterval; let duration: CFTimeInterval; let easing: Easing }
    private var jobs: [ObjectIdentifier: Job] = [:]
    private var timer: Timer?

    func animate(_ w: NSWindow, to target: NSRect, duration: TimeInterval, easing: Easing = .inOut) {
        jobs[ObjectIdentifier(w)] = Job(window: w, from: w.frame, to: target,
                                        start: CACurrentMediaTime(), duration: max(0.01, duration), easing: easing)
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func cancel(_ w: NSWindow) { jobs[ObjectIdentifier(w)] = nil }

    private func step() {
        let now = CACurrentMediaTime()
        for (id, j) in jobs {
            let p = min(1, (now - j.start) / j.duration)
            let e = j.easing.apply(p)
            func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(e) }
            let f = NSRect(x: lerp(j.from.minX, j.to.minX), y: lerp(j.from.minY, j.to.minY),
                           width: lerp(j.from.width, j.to.width), height: lerp(j.from.height, j.to.height))
            j.window.setFrame(p >= 1 ? j.to : f.integral, display: true)
            if p >= 1 { jobs[id] = nil }
        }
        if jobs.isEmpty { timer?.invalidate(); timer = nil }
    }
}

func animateWindow(_ w: NSWindow, to frame: NSRect, duration: TimeInterval = 0.32, easing: Easing = .inOut) {
    WindowAnimator.shared.animate(w, to: frame, duration: duration, easing: easing)
}
