import AppKit
import SwiftUI
import Combine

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
}

/// Transparent overlay that lets you drag a widget around while in edit mode.
final class DragOverlay: NSView {
    var onDragEnd: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private let grid: CGFloat = 5

    override func draw(_ dirtyRect: NSRect) {
        let r = CGFloat(AppSettings.shared.cornerRadius) - 1.5
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: r, yRadius: r)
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

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var windows: [WidgetKind: WidgetWindow] = [:]
    private var glassViews: [WidgetKind: NSView] = [:]
    private var overlays: [WidgetKind: DragOverlay] = [:]
    private var settingsWindow: NSWindow?

    private let clock = ClockModel()
    private let battery = BatteryModel()
    private let weather = WeatherModel()
    private let settings = AppSettings.shared
    private let state = AppState()
    private let defaults = UserDefaults.standard
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        clock.start()
        battery.start()
        weather.start()
        updateStatusItem()
        for k in WidgetKind.allCases where settings.isVisible(k) { buildWindow(k) }
        observeSettings()
        Updater.shared.startAutomaticChecks()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // macOS may re-apply the frosted state on activation changes / wake; re-assert our glass settings.
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(reapplyGlass), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reapplyGlass),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reapplyGlass),
                                                          name: NSWorkspace.didWakeNotification, object: nil)

        // First launch with the icon hidden would leave no way in, so show Settings then.
        if !settings.showMenuBarIcon { openSettings() }
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) brings up Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    private func observeSettings() {
        // Glass look changes: apply live.
        Publishers.MergeMany(
            settings.$glassVariant.map { _ in () }.eraseToAnyPublisher(),
            settings.$tint.map { _ in () }.eraseToAnyPublisher(),
            settings.$cornerRadius.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(3)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.reapplyGlass() }
        .store(in: &bag)

        // Turning "keep clear" off can't be undone live on an existing view, so rebuild.
        settings.$keepGlassActive.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuildAll() }.store(in: &bag)

        settings.$showMenuBarIcon.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItem() }.store(in: &bag)

        for k in WidgetKind.allCases {
            let pub: Published<Bool>.Publisher
            switch k {
            case .calendar: pub = settings.$showCalendar
            case .battery: pub = settings.$showBattery
            case .weather: pub = settings.$showWeather
            }
            pub.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] show in
                guard let self = self else { return }
                if show { if self.windows[k] == nil { self.buildWindow(k) } } else { self.removeWindow(k) }
            }.store(in: &bag)
        }

        state.$editMode.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.applyEditMode(on) }.store(in: &bag)
        state.$resetPositionsRequest.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.resetPositions() }.store(in: &bag)
    }

    // MARK: Status item / menu

    private func updateStatusItem() {
        if settings.showMenuBarIcon {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "MacWod")
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(item("Settings…", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(item(state.editMode ? "Done Editing" : "Edit Widget Positions", #selector(toggleEdit), "e"))
        menu.addItem(item("Refresh Weather", #selector(refreshWeather), "r"))
        menu.addItem(.separator())
        if case .available(let b) = Updater.shared.status {
            menu.addItem(item("Install Update (build \(b))…", #selector(installUpdate)))
        } else {
            menu.addItem(item("Check for Updates…", #selector(checkUpdates)))
        }
        menu.addItem(item("Hide Menu Bar Icon", #selector(hideIcon)))
        menu.addItem(item("Quit MacWod", #selector(quit), "q"))
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    // MARK: Settings window

    @objc func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(weather: weather, state: state))
            let w = NSWindow(contentViewController: host)
            w.title = "MacWod Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        if state.editMode { state.editMode = false }
    }

    // MARK: Widget windows

    private var normalLevel: NSWindow.Level {
        // Just above the wallpaper, below Finder's desktop icons, like system widgets.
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
        w.level = state.editMode ? editLevel : normalLevel
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = !state.editMode
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)

        let content: NSView
        switch k {
        case .calendar: content = NSHostingView(rootView: CalendarWidgetView(clock: clock))
        case .battery: content = NSHostingView(rootView: BatteryWidgetView(battery: battery))
        case .weather: content = NSHostingView(rootView: WeatherWidgetView(weather: weather))
        }

        let container = NSView(frame: NSRect(origin: .zero, size: k.size))
        let glass = Glass.make(content: content)
        glass.frame = container.bounds
        glass.autoresizingMask = [.width, .height]
        container.addSubview(glass)

        let overlay = DragOverlay(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = !state.editMode
        overlay.onDragEnd = { [weak self, weak w] in
            guard let self = self, let w = w else { return }
            self.saveOrigin(k, w.frame.origin)
        }
        container.addSubview(overlay)

        w.contentView = container
        w.orderFront(nil)
        windows[k] = w
        glassViews[k] = glass
        overlays[k] = overlay

        // Re-assert once the view is on screen (AppKit can set the subdued state while attaching).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.reapplyGlass() }
    }

    private func removeWindow(_ k: WidgetKind) {
        windows[k]?.orderOut(nil)
        windows[k] = nil
        glassViews[k] = nil
        overlays[k] = nil
    }

    private func rebuildAll() {
        for k in WidgetKind.allCases {
            removeWindow(k)
            if settings.isVisible(k) { buildWindow(k) }
        }
    }

    @objc private func reapplyGlass() {
        for (_, g) in glassViews { Glass.configure(g) }
        for (_, o) in overlays { o.needsDisplay = true }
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
        return NSScreen.screens.contains(where: { $0.frame.intersects(r) }) ? p : nil
    }

    private func saveOrigin(_ k: WidgetKind, _ p: NSPoint) {
        defaults.set(NSStringFromPoint(p), forKey: "origin.\(k.rawValue)")
    }

    private func applyEditMode(_ on: Bool) {
        for (k, w) in windows {
            w.level = on ? editLevel : normalLevel
            w.ignoresMouseEvents = !on
            overlays[k]?.isHidden = !on
            if let cv = w.contentView { w.invalidateCursorRects(for: cv) }
        }
    }

    private func resetPositions() {
        for k in WidgetKind.allCases {
            defaults.removeObject(forKey: "origin.\(k.rawValue)")
            windows[k]?.setFrameOrigin(defaultOrigin(k))
        }
    }

    // MARK: Actions

    @objc private func installUpdate() { Updater.shared.install() }

    @objc private func checkUpdates() {
        openSettings()
        Updater.shared.check()
    }

    @objc private func toggleEdit() { state.editMode.toggle() }
    @objc private func refreshWeather() { weather.refresh() }
    @objc private func hideIcon() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Hide the MacWod menu bar icon?"
        a.informativeText = "To get back to Settings later, open MacWod again from Applications, Launchpad or Spotlight. You can turn the icon back on there."
        a.addButton(withTitle: "Hide Icon")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { settings.showMenuBarIcon = false }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func screensChanged() {
        for (k, w) in windows where !NSScreen.screens.contains(where: { $0.frame.intersects(w.frame) }) {
            w.setFrameOrigin(defaultOrigin(k))
        }
    }
}
