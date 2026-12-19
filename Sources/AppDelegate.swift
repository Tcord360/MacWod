import AppKit
import SwiftUI
import ServiceManagement

enum WidgetKind: String, CaseIterable {
    case calendar, battery, weather

    static let small: CGFloat = 165
    static let gap: CGFloat = 15

    var size: NSSize {
        switch self {
        case .calendar, .battery: return NSSize(width: Self.small, height: Self.small)
        case .weather: return NSSize(width: Self.small * 2 + Self.gap, height: Self.small)
        }
    }

    var title: String {
        switch self {
        case .calendar: return "Calendar"
        case .battery: return "Battery"
        case .weather: return "Weather"
        }
    }
}

// MARK: - Window

final class WidgetWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Transparent overlay that lets you drag a widget around while in edit mode.
final class DragOverlay: NSView {
    var onDragEnd: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private let grid: CGFloat = 5

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                                xRadius: AppDelegate.cornerRadius - 1.5, yRadius: AppDelegate.cornerRadius - 1.5)
        path.lineWidth = 2
        path.setLineDash([6, 4], count: 2, phase: 0)
        NSColor.white.withAlphaComponent(0.8).setStroke()
        path.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let m = NSEvent.mouseLocation
        var o = NSPoint(x: startOrigin.x + m.x - startMouse.x, y: startOrigin.y + m.y - startMouse.y)
        o.x = (o.x / grid).rounded() * grid
        o.y = (o.y / grid).rounded() * grid
        w.setFrameOrigin(o)
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        onDragEnd?()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let cornerRadius: CGFloat = 24

    private var statusItem: NSStatusItem!
    private var windows: [WidgetKind: WidgetWindow] = [:]
    private var overlays: [WidgetKind: DragOverlay] = [:]
    private let clock = ClockModel()
    private let battery = BatteryModel()
    private let weather = WeatherModel()
    private let defaults = UserDefaults.standard
    private var editMode = false

    private var darkerGlass: Bool {
        get { defaults.bool(forKey: "darkerGlass") }
        set { defaults.set(newValue, forKey: "darkerGlass") }
    }

    private func isVisible(_ k: WidgetKind) -> Bool {
        defaults.object(forKey: "show.\(k.rawValue)") as? Bool ?? true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        clock.start()
        battery.start()
        weather.start()
        setupStatusItem()
        buildAllWindows()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Status item / menu

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "MacWod")
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "MacWod — Clear Widgets", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let edit = item(editMode ? "Done Editing" : "Edit Widget Positions…", #selector(toggleEdit), "e")
        menu.addItem(edit)
        menu.addItem(item("Reset Positions", #selector(resetPositions)))
        menu.addItem(.separator())

        for k in WidgetKind.allCases {
            let i = item("Show \(k.title)", #selector(toggleWidget(_:)))
            i.representedObject = k.rawValue
            i.state = isVisible(k) ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())

        let dg = item("Slightly Darker Glass", #selector(toggleDarker))
        dg.state = darkerGlass ? .on : .off
        menu.addItem(dg)

        let loc = NSMenuItem(title: "Weather Location", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let cur = item("Use Current Location", #selector(useCurrentLocation))
        cur.state = weather.usingCurrentLocation ? .on : .off
        sub.addItem(cur)
        let city = item(weather.usingCurrentLocation ? "Set City…" : "City: \(weather.place)…", #selector(setCity))
        city.state = weather.usingCurrentLocation ? .off : .on
        sub.addItem(city)
        loc.submenu = sub
        menu.addItem(loc)
        menu.addItem(item("Refresh Weather", #selector(refreshWeather), "r"))
        menu.addItem(.separator())

        let login = item("Open at Login", #selector(toggleLogin))
        if #available(macOS 13, *) {
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        }
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit MacWod", #selector(quit), "q"))
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    // MARK: Windows

    private func buildAllWindows() {
        for k in WidgetKind.allCases {
            windows[k]?.orderOut(nil)
            windows[k] = nil
            overlays[k] = nil
            if isVisible(k) { buildWindow(k) }
        }
    }

    private var normalLevel: NSWindow.Level {
        // Just above the wallpaper, below Finder's desktop icons — like system widgets.
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    }

    private var editLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    private func buildWindow(_ k: WidgetKind) {
        let frame = NSRect(origin: savedOrigin(k) ?? defaultOrigin(k), size: k.size)
        let w = WidgetWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = editMode ? editLevel : normalLevel
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = !editMode
        w.isReleasedWhenClosed = false

        let content: NSView
        switch k {
        case .calendar: content = NSHostingView(rootView: CalendarWidgetView(clock: clock))
        case .battery: content = NSHostingView(rootView: BatteryWidgetView(battery: battery))
        case .weather: content = NSHostingView(rootView: WeatherWidgetView(weather: weather))
        }

        let container = NSView(frame: NSRect(origin: .zero, size: k.size))
        let glass = Glass.make(cornerRadius: Self.cornerRadius, darker: darkerGlass, content: content)
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)

        let overlay = DragOverlay(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = !editMode
        overlay.onDragEnd = { [weak self, weak w] in
            guard let self = self, let w = w else { return }
            self.saveOrigin(k, w.frame.origin)
        }
        container.addSubview(overlay)

        w.contentView = container
        w.orderFront(nil)
        windows[k] = w
        overlays[k] = overlay
    }

    private func defaultOrigin(_ k: WidgetKind) -> NSPoint {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let left = vf.minX + 20
        let topRowY = vf.maxY - 20 - WidgetKind.small
        switch k {
        case .calendar: return NSPoint(x: left, y: topRowY)
        case .battery: return NSPoint(x: left + WidgetKind.small + WidgetKind.gap, y: topRowY)
        case .weather: return NSPoint(x: left, y: topRowY - WidgetKind.gap - WidgetKind.small)
        }
    }

    private func savedOrigin(_ k: WidgetKind) -> NSPoint? {
        guard let s = defaults.string(forKey: "origin.\(k.rawValue)") else { return nil }
        let p = NSPointFromString(s)
        let r = NSRect(origin: p, size: k.size)
        // Only use it if it's still on a connected screen.
        return NSScreen.screens.contains(where: { $0.frame.intersects(r) }) ? p : nil
    }

    private func saveOrigin(_ k: WidgetKind, _ p: NSPoint) {
        defaults.set(NSStringFromPoint(p), forKey: "origin.\(k.rawValue)")
    }

    // MARK: Actions

    @objc private func toggleEdit() {
        editMode.toggle()
        for (k, w) in windows {
            w.level = editMode ? editLevel : normalLevel
            w.ignoresMouseEvents = !editMode
            overlays[k]?.isHidden = !editMode
            w.invalidateCursorRects(for: w.contentView!)
        }
    }

    @objc private func resetPositions() {
        for k in WidgetKind.allCases {
            defaults.removeObject(forKey: "origin.\(k.rawValue)")
            windows[k]?.setFrameOrigin(defaultOrigin(k))
        }
    }

    @objc private func toggleWidget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let k = WidgetKind(rawValue: raw) else { return }
        let show = !isVisible(k)
        defaults.set(show, forKey: "show.\(k.rawValue)")
        if show {
            buildWindow(k)
        } else {
            windows[k]?.orderOut(nil)
            windows[k] = nil
            overlays[k] = nil
        }
    }

    @objc private func toggleDarker() {
        darkerGlass.toggle()
        buildAllWindows()
    }

    @objc private func useCurrentLocation() { weather.useCurrentLocation() }

    @objc private func setCity() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Weather location"
        alert.informativeText = "Type a city name (for example: Harmelen, Utrecht, London)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = weather.usingCurrentLocation ? "" : weather.place
        alert.accessoryView = field
        alert.addButton(withTitle: "Set")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        weather.setCity(q) { ok in
            if !ok {
                let a = NSAlert()
                a.messageText = "Couldn't find “\(q)”."
                a.runModal()
            }
        }
    }

    @objc private func refreshWeather() { weather.refresh() }

    @objc private func toggleLogin() {
        guard #available(macOS 13, *) else { return }
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Open at Login"
            a.informativeText = "Move MacWod to your Applications folder and try again.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func screensChanged() {
        for (k, w) in windows {
            if !NSScreen.screens.contains(where: { $0.frame.intersects(w.frame) }) {
                w.setFrameOrigin(defaultOrigin(k))
            }
        }
    }
}

// MARK: - Glass

enum Glass {
    static func make(cornerRadius: CGFloat, darker: Bool, content: NSView) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .clear
            g.cornerRadius = cornerRadius
            if darker { g.tintColor = NSColor.black.withAlphaComponent(0.18) }
            g.contentView = content
            return g
        }
        #endif
        // Older macOS: closest thing is a light, behind-window blur.
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .vibrantDark)
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        v.alphaValue = darker ? 1.0 : 0.85
        content.frame = v.bounds
        content.autoresizingMask = [.width, .height]
        v.addSubview(content)
        return v
    }
}
