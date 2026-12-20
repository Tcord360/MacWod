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

    static let freeMin = NSSize(width: 110, height: 110)
    static let freeMax = NSSize(width: CGFloat(maxCells) * pitch - gap, height: CGFloat(maxCells) * pitch - gap)

    static func screen(for r: NSRect) -> NSScreen? {
        NSScreen.screens.max(by: { area($0.frame.intersection(r)) < area($1.frame.intersection(r)) })
            .flatMap { area($0.frame.intersection(r)) > 0 ? $0 : nil } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func area(_ r: NSRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    static func size(cols: Int, rows: Int) -> NSSize {
        NSSize(width: CGFloat(cols) * pitch - gap, height: CGFloat(rows) * pitch - gap)
    }

    /// A frame at grid position (col,row) with the given span, on the main screen.
    static func frame(col: Int, row: Int, cols: Int, rows: Int) -> NSRect {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let s = size(cols: cols, rows: rows)
        return NSRect(x: vf.minX + margin + CGFloat(col) * pitch,
                      y: vf.maxY - margin - CGFloat(row) * pitch - s.height,
                      width: s.width, height: s.height)
    }

    /// Nearest grid slot and whole-cell size for any frame.
    static func snap(_ f: NSRect) -> NSRect {
        let vf = screen(for: f)?.visibleFrame ?? f
        let left = vf.minX + margin
        let top = vf.maxY - margin

        let cols = clamp(Int(((f.width + gap) / pitch).rounded()), 1, maxCells)
        let rows = clamp(Int(((f.height + gap) / pitch).rounded()), 1, maxCells)
        let s = size(cols: cols, rows: rows)

        let maxCol = max(0, Int(floor((vf.width - 2 * margin - s.width) / pitch + 0.001)))
        let maxRow = max(0, Int(floor((vf.height - 2 * margin - s.height) / pitch + 0.001)))
        let col = clamp(Int(((f.minX - left) / pitch).rounded()), 0, maxCol)
        let row = clamp(Int(((top - f.maxY) / pitch).rounded()), 0, maxRow)

        return NSRect(x: left + CGFloat(col) * pitch, y: top - CGFloat(row) * pitch - s.height,
                      width: s.width, height: s.height)
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
}

/// Transparent overlay shown in edit mode: drag anywhere to move, drag the
/// bottom-right handle to resize.
final class DragOverlay: NSView {
    enum Mode { case move, resize }

    var onChanged: ((NSRect, Mode) -> Void)?
    var onEnded: ((NSRect, Mode) -> Void)?

    private var mode = Mode.move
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
        startFrame = window?.frame ?? .zero
        if mode == .move { NSCursor.closedHand.push() }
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
            let width = min(max(startFrame.width + dx, Grid.freeMin.width), Grid.freeMax.width)
            let height = min(max(startFrame.height - dy, Grid.freeMin.height), Grid.freeMax.height)
            f = NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height)
        }
        w.setFrame(f, display: true)
        onChanged?(f, mode)
    }

    override func mouseUp(with event: NSEvent) {
        if mode == .move { NSCursor.pop() }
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
final class GhostWindow: NSWindow {
    private let box = NSView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        alphaValue = 0
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        box.layer?.borderWidth = 1.5
        box.autoresizingMask = [.width, .height]
        contentView = box
    }

    override var canBecomeKey: Bool { false }

    func show(_ target: NSRect, below w: NSWindow) {
        box.layer?.cornerRadius = CGFloat(AppSettings.shared.cornerRadius)
        level = w.level
        if alphaValue < 0.01 {
            setFrame(target, display: true)
            order(.below, relativeTo: w.windowNumber)
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.15
                animator().alphaValue = 1
            }
        } else if frame != target {
            order(.below, relativeTo: w.windowNumber)
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.16
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animator().setFrame(target, display: true)
            }
        }
    }

    func hide() {
        guard alphaValue > 0 else { return }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.18
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in self?.orderOut(nil) })
    }
}

/// Smooth ease-in-out window move/resize.
func animateWindow(_ w: NSWindow, to frame: NSRect, duration: TimeInterval = 0.32) {
    NSAnimationContext.runAnimationGroup { c in
        c.duration = duration
        c.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
        c.allowsImplicitAnimation = true
        w.animator().setFrame(frame, display: true)
    }
}
