import AppKit
import SwiftUI
import Combine

enum WidgetKind: String, CaseIterable {
    case calendar, battery, weather, connectivity, nowPlaying, sliders, toggles

    static let small: CGFloat = 165
    static let gap: CGFloat = 15

    var size: NSSize {
        switch self {
        case .weather, .sliders: return NSSize(width: Self.small * 2 + Self.gap, height: Self.small)
        default: return NSSize(width: Self.small, height: Self.small)
        }
    }

    var title: String {
        switch self {
        case .calendar: return "Calendar"
        case .battery: return "Battery"
        case .weather: return "Weather"
        case .connectivity: return "Wi-Fi, Bluetooth & AirDrop"
        case .nowPlaying: return "Now Playing"
        case .sliders: return "Display & Sound"
        case .toggles: return "Quick Toggles"
        }
    }

    /// Classic widgets sit on one big glass panel; Control Center widgets are made of
    /// separate glass pieces and take clicks.
    var isControlCenter: Bool {
        switch self {
        case .connectivity, .nowPlaying, .sliders, .toggles: return true
        default: return false
        }
    }

    static let classic: [WidgetKind] = [.calendar, .battery, .weather]
    static let controlCenter: [WidgetKind] = [.connectivity, .nowPlaying, .sliders, .toggles]

    /// Default grid slot: (col, row, cols, rows)
    var defaultSlot: (Int, Int, Int, Int) {
        switch self {
        case .calendar: return (0, 0, 1, 1)
        case .battery: return (1, 0, 1, 1)
        case .weather: return (0, 1, 2, 1)
        case .connectivity: return (0, 2, 1, 1)
        case .nowPlaying: return (1, 2, 1, 1)
        case .toggles: return (2, 0, 1, 1)
        case .sliders: return (2, 1, 2, 1)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var windows: [WidgetKind: WidgetWindow] = [:]
    private var glassViews: [WidgetKind: NSView] = [:]
    private var overlays: [WidgetKind: DragOverlay] = [:]
    private var settingsWindow: NSWindow?
    private let ghost = GhostCanvas()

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
        SystemControls.shared.start()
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

        settings.$visible.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] vis in
            guard let self = self else { return }
            for k in WidgetKind.allCases {
                let show = vis.contains(k.rawValue)
                if show, self.windows[k] == nil { self.buildWindow(k) }
                if !show, self.windows[k] != nil { self.removeWindow(k) }
            }
        }.store(in: &bag)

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
        menu.addItem(item(state.editMode ? "Done Editing" : "Edit Widgets", #selector(toggleEdit), "e"))
        let free = item("Free Edit (Ignore Grid)", #selector(toggleFree), "f")
        free.state = settings.freeEdit ? .on : .off
        menu.addItem(free)
        menu.addItem(item("Refresh Weather", #selector(refreshWeather), "r"))
        menu.addItem(.separator())
        let up = Updater.shared
        switch up.status {
        case .available(let b):
            menu.addItem(item("Update to Build \(b)", #selector(installUpdate)))
        case .checking:
            menu.addItem(disabled("Checking for Updates…"))
        case .downloading:
            menu.addItem(disabled("Downloading Update…"))
        case .installing:
            menu.addItem(disabled("Installing Update…"))
        default:
            menu.addItem(item("Check for Updates", #selector(checkUpdates), "u"))
        }
        menu.addItem(disabled("MacWod \(up.currentVersion)"))
        menu.addItem(item("Hide Menu Bar Icon", #selector(hideIcon)))
        menu.addItem(item("Quit MacWod", #selector(quit), "q"))
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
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
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 3)
    }

    /// Control Center widgets sit just above the desktop icons so they can be clicked;
    /// classic widgets sit below the icons like Apple's.
    private func level(for k: WidgetKind, editing: Bool) -> NSWindow.Level {
        if editing { return editLevel }
        return k.isControlCenter ? NSWindow.Level(rawValue: editLevel.rawValue - 2) : normalLevel
    }

    private func buildWindow(_ k: WidgetKind) {
        let frame = savedFrame(k) ?? defaultFrame(k)
        let w = WidgetWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = level(for: k, editing: state.editMode)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = !(state.editMode || k.isControlCenter)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)

        let content: NSView
        switch k {
        case .calendar:
            content = NSHostingView(rootView: ScaledWidget { _ in CalendarWidgetView(clock: self.clock) })
        case .battery:
            content = NSHostingView(rootView: ScaledWidget { size in BatterySwitcher(battery: self.battery, size: size) })
        case .weather:
            content = NSHostingView(rootView: ScaledWidget { size in
                WeatherWidgetView(weather: self.weather, designWidth: size.width) })
        case .connectivity:
            content = ClickHostingView(rootView: RealScaled { size, s in ConnectivityWidgetView(size: size, s: s) })
        case .nowPlaying:
            content = ClickHostingView(rootView: RealScaled { size, s in NowPlayingWidgetView(size: size, s: s) })
        case .sliders:
            content = ClickHostingView(rootView: RealScaled { size, s in SlidersWidgetView(size: size, s: s) })
        case .toggles:
            content = ClickHostingView(rootView: RealScaled { size, s in TogglesWidgetView(size: size, s: s) })
        }

        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        if k.isControlCenter {
            // The pieces draw their own glass.
            content.frame = container.bounds
            content.autoresizingMask = [.width, .height]
            container.addSubview(content)
        } else {
            let glass = Glass.make(content: content)
            glass.frame = container.bounds
            glass.autoresizingMask = [.width, .height]
            container.addSubview(glass)
            glassViews[k] = glass
        }

        let overlay = DragOverlay(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = !state.editMode
        overlay.onChanged = { [weak self] f, _ in
            guard let self = self else { return }
            if self.settings.freeEdit { self.ghost.hide() } else { self.ghost.show(Grid.snap(f)) }
        }
        overlay.onEnded = { [weak self, weak w] f, _ in
            guard let self = self, let w = w else { return }
            self.ghost.hide()
            if self.settings.freeEdit {
                self.saveFrame(k, f, free: true)
            } else {
                let target = Grid.snap(f)
                animateWindow(w, to: target)
                self.saveFrame(k, target, free: false)
            }
        }
        container.addSubview(overlay)

        w.contentView = container
        w.orderFront(nil)
        windows[k] = w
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

    private func defaultFrame(_ k: WidgetKind) -> NSRect {
        let (c, r, cs, rs) = k.defaultSlot
        return Grid.snap(Grid.frame(col: c, row: r, cols: cs, rows: rs))
    }

    private func onScreen(_ r: NSRect) -> Bool {
        NSScreen.screens.contains(where: { $0.frame.intersects(r) })
    }

    private func savedFrame(_ k: WidgetKind) -> NSRect? {
        if let s = defaults.string(forKey: "frame.\(k.rawValue)") {
            let r = NSRectFromString(s)
            if r.width >= 50, r.height >= 50, onScreen(r) { return r }
        }
        // Older versions saved only the position.
        if let s = defaults.string(forKey: "origin.\(k.rawValue)") {
            let r = NSRect(origin: NSPointFromString(s), size: k.size)
            if onScreen(r) { return r }
        }
        return nil
    }

    private func saveFrame(_ k: WidgetKind, _ r: NSRect, free: Bool) {
        defaults.set(NSStringFromRect(r), forKey: "frame.\(k.rawValue)")
        defaults.set(free, forKey: "free.\(k.rawValue)")
        defaults.removeObject(forKey: "origin.\(k.rawValue)")
    }

    private func applyEditMode(_ on: Bool) {
        if on { ghost.prepare(level: editLevel) } else { ghost.teardown() }
        for (k, w) in windows {
            w.level = level(for: k, editing: on)
            w.ignoresMouseEvents = !(on || k.isControlCenter)
            overlays[k]?.isHidden = !on
            if let cv = w.contentView { w.invalidateCursorRects(for: cv) }
        }
    }

    private func resetPositions() {
        for k in WidgetKind.allCases {
            defaults.removeObject(forKey: "origin.\(k.rawValue)")
            defaults.removeObject(forKey: "frame.\(k.rawValue)")
            defaults.removeObject(forKey: "free.\(k.rawValue)")
            if let w = windows[k] { animateWindow(w, to: defaultFrame(k), duration: 0.45) }
        }
    }

    // MARK: Actions

    @objc private func installUpdate() { Updater.shared.install() }

    /// Checks right from the menu bar and reports the result in a small alert.
    @objc private func checkUpdates() {
        let up = Updater.shared
        up.check {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            switch up.status {
            case .available(let b):
                a.messageText = "A new version of MacWod is available"
                a.informativeText = "Build \(b) is ready (you have build \(up.currentBuild)). MacWod will restart after updating."
                a.addButton(withTitle: "Update Now")
                a.addButton(withTitle: "Later")
                if a.runModal() == .alertFirstButtonReturn { up.install() }
                return
            case .upToDate:
                a.messageText = "MacWod is up to date"
                a.informativeText = "You have the latest version, \(up.currentVersion)."
            case .failed(let msg):
                a.alertStyle = .warning
                a.messageText = "Couldn't check for updates"
                a.informativeText = msg
            default:
                return
            }
            a.runModal()
        }
    }

    @objc private func toggleEdit() { state.editMode.toggle() }
    @objc private func toggleFree() { settings.freeEdit.toggle() }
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
        if state.editMode { ghost.prepare(level: editLevel) }
        for (k, w) in windows where !onScreen(w.frame) {
            w.setFrame(defaultFrame(k), display: true)
        }
    }
}
