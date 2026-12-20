import AppKit
import SwiftUI
import Combine

enum WidgetKind: String, CaseIterable, Codable {
    // Classic widgets
    case calendar, battery, weather
    // Control Center groups
    case connectivity, nowPlaying, sliders, toggles
    // Single Control Center pieces
    case wifi, bluetooth, airdrop, display, sound, darkMode, keepAwake, screenshot, lock

    static let small: CGFloat = 165
    static let gap: CGFloat = 15

    static let classic: [WidgetKind] = [.calendar, .battery, .weather]
    static let controlCenter: [WidgetKind] = [.connectivity, .nowPlaying, .sliders, .toggles]
    static let modules: [WidgetKind] = [.wifi, .bluetooth, .airdrop, .display, .sound, .darkMode, .keepAwake, .screenshot, .lock]

    var title: String {
        switch self {
        case .calendar: return "Calendar"
        case .battery: return "Battery"
        case .weather: return "Weather"
        case .connectivity: return "Wi-Fi, Bluetooth & AirDrop"
        case .nowPlaying: return "Now Playing"
        case .sliders: return "Display & Sound"
        case .toggles: return "Quick Toggles"
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        case .airdrop: return "AirDrop"
        case .display: return "Display"
        case .sound: return "Sound"
        case .darkMode: return "Dark Mode"
        case .keepAwake: return "Keep Awake"
        case .screenshot: return "Screenshot"
        case .lock: return "Lock Screen"
        }
    }

    /// Control Center pieces: separate glass, clickable, half-size grid.
    var isControlCenter: Bool { !Self.classic.contains(self) }
    var isFine: Bool { isControlCenter }

    /// Default grid slot (col, row, cols, rows), in fine cells for Control Center pieces.
    var defaultSlot: (Int, Int, Int, Int) {
        switch self {
        case .calendar: return (0, 0, 1, 1)
        case .battery: return (1, 0, 1, 1)
        case .weather: return (0, 1, 2, 1)
        case .connectivity: return (0, 4, 2, 3)
        case .nowPlaying: return (2, 4, 2, 2)
        case .toggles: return (4, 0, 2, 2)
        case .sliders: return (4, 2, 4, 2)
        case .wifi, .bluetooth, .airdrop: return (0, 8, 2, 1)
        case .display, .sound: return (0, 8, 4, 1)
        case .darkMode, .keepAwake, .screenshot, .lock: return (0, 8, 1, 1)
        }
    }

    /// The size the content is designed at; resizing scales from this.
    var baseSize: NSSize {
        let (_, _, c, r) = defaultSlot
        return Grid.size(cols: c, rows: r, fine: isFine)
    }

    var size: NSSize { baseSize }

    /// Looks you can switch between with the top-right button in edit mode.
    var styles: [(id: String, name: String)] {
        switch self {
        case .calendar: return [("month", "Month"), ("date", "Today's Date")]
        case .battery: return [("auto", "Automatic"), ("mac", "This Mac Only"), ("two", "Up to 2 Devices"), ("four", "Up to 4 Devices")]
        case .weather: return [("full", "Hourly Forecast"), ("simple", "Current Conditions")]
        case .connectivity: return [("pills", "Buttons with Labels"), ("icons", "Icons Only")]
        case .nowPlaying: return [("full", "Artwork & Controls"), ("controls", "Controls Only")]
        case .sliders: return [("both", "Display & Sound"), ("display", "Display Only"), ("sound", "Sound Only")]
        case .toggles: return [("four", "Four Toggles"), ("two", "Dark Mode & Keep Awake")]
        case .wifi, .bluetooth, .airdrop: return [("pill", "Button with Label"), ("icon", "Icon Only")]
        default: return [("default", "Default")]
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    // Everything is keyed by widget instance id, so the same kind can be on the desktop many times.
    private var windows: [String: WidgetWindow] = [:]
    private var glassViews: [String: NSView] = [:]
    private var overlays: [String: DragOverlay] = [:]
    private var kinds: [String: WidgetKind] = [:]
    private var settingsWindow: NSWindow?
    private let ghost = GhostCanvas()

    private let clock = ClockModel()
    private let battery = BatteryModel()
    private let weather = WeatherModel()
    private let settings = AppSettings.shared
    private let state = AppState()
    private let defaults = UserDefaults.standard
    private var bag = Set<AnyCancellable>()
    private var gallery: GalleryPanel?
    private var galleryDragOffset = NSPoint.zero
    private var galleryDragID: String?
    // Sidebar dodging: which drag we're tracking, and whether it has cleared the sidebar yet.
    private var dodgeDragID: String?
    private var dodgeArmed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Layout v2: the Wi-Fi group got Apple's taller proportions; drop its old saved size.
        if defaults.integer(forKey: "layoutVersion") < 2 {
            defaults.removeObject(forKey: "frame.connectivity")
            defaults.set(2, forKey: "layoutVersion")
        }
        clock.start()
        battery.start()
        weather.start()
        SystemControls.shared.start()
        updateStatusItem()
        for inst in settings.instances { buildWindow(inst) }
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
            settings.$ccGlassVariant.map { _ in () }.eraseToAnyPublisher(),
            settings.$tint.map { _ in () }.eraseToAnyPublisher(),
            settings.$cornerRadius.map { _ in () }.eraseToAnyPublisher()
        )
        .dropFirst(4)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.reapplyGlass() }
        .store(in: &bag)

        // Turning "keep clear" off can't be undone live on an existing view, so rebuild.
        settings.$keepGlassActive.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rebuildAll() }.store(in: &bag)

        settings.$showMenuBarIcon.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItem() }.store(in: &bag)

        // Keep the windows in step with the list of widgets (e.g. toggles in Settings).
        settings.$instances.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] list in
            guard let self = self else { return }
            let ids = Set(list.map { $0.id })
            for inst in list where self.windows[inst.id] == nil { self.buildWindow(inst) }
            for id in self.windows.keys where !ids.contains(id) { self.removeWindow(id) }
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
        let edit = item("Edit Mode", #selector(toggleEdit), "e")
        edit.state = state.editMode ? .on : .off
        menu.addItem(edit)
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

    private var editLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 3)
    }

    /// Widgets sit just above the desktop icons so they can be clicked and right-clicked.
    private func level(editing: Bool) -> NSWindow.Level {
        editing ? editLevel : NSWindow.Level(rawValue: editLevel.rawValue - 2)
    }

    /// The live widget content (also used, smaller, for the gallery previews).
    private func widgetContent(_ id: String, _ k: WidgetKind) -> AnyView {
        switch k {
        case .calendar:
            return AnyView(ScaledWidget { _ in CalendarStyled(id: id, clock: self.clock) })
        case .battery:
            return AnyView(ScaledWidget { size in BatterySwitcher(id: id, battery: self.battery, size: size) })
        case .weather:
            return AnyView(ScaledWidget { size in WeatherStyled(id: id, weather: self.weather, designWidth: size.width) })
        default:
            return AnyView(RealScaled(base: k.baseSize) { size, s in ControlCenterContent(id: id, kind: k, size: size, s: s) })
        }
    }

    private func galleryPreview(_ k: WidgetKind) -> AnyView {
        let id = "preview.\(k.rawValue)"
        if k.isControlCenter { return widgetContent(id, k) }
        return AnyView(widgetContent(id, k).background(GlassPlate(radius: 24 * Gallery.scale, controlCenter: false)))
    }

    private func buildWindow(_ inst: WidgetInstance, frame given: NSRect? = nil) {
        let id = inst.id, k = inst.kind
        let frame = given ?? savedFrame(id, k) ?? defaultFrame(k)
        let w = WidgetWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = level(editing: state.editMode)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        w.ignoresMouseEvents = false
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)

        let host = ClickHostingView(rootView: widgetContent(id, k))
        host.menuProvider = { [weak self] in self?.contextMenu(id) }
        let content: NSView = host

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
            glassViews[id] = glass
        }

        let overlay = DragOverlay(frame: container.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = !state.editMode
        overlay.onChanged = { [weak self, weak w] f, mode in
            guard let self = self, let w = w else { return }
            self.dropFeedback(id, k, w, f, allowRemove: mode == .move)
        }
        overlay.onEnded = { [weak self, weak w] f, mode in
            guard let self = self, let w = w else { return }
            self.finishDrop(id, k, w, f, allowRemove: mode == .move)
        }
        overlay.minSize = Grid.freeMin(fine: k.isFine)
        overlay.onRemove = { [weak self] in self?.removeWidget(id) }
        if k.styles.count > 1 {
            overlay.onStyle = { [weak self] button in self?.showStyleMenu(id, from: button) }
        }
        container.addSubview(overlay)

        w.contentView = container
        w.orderFront(nil)
        windows[id] = w
        overlays[id] = overlay
        kinds[id] = k

        // Re-assert once the view is on screen (AppKit can set the subdued state while attaching).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.reapplyGlass() }
    }

    private func removeWindow(_ id: String) {
        windows[id]?.orderOut(nil)
        windows[id] = nil
        glassViews[id] = nil
        overlays[id] = nil
        kinds[id] = nil
    }

    private func rebuildAll() {
        for id in Array(windows.keys) { removeWindow(id) }
        for inst in settings.instances { buildWindow(inst) }
    }

    @objc private func reapplyGlass() {
        for (_, g) in glassViews { Glass.configure(g) }
        for (_, o) in overlays { o.needsDisplay = true }
    }

    private func defaultFrame(_ k: WidgetKind) -> NSRect {
        let (c, r, cs, rs) = k.defaultSlot
        return Grid.snap(Grid.frame(col: c, row: r, cols: cs, rows: rs, fine: k.isFine), fine: k.isFine)
    }

    private func onScreen(_ r: NSRect) -> Bool {
        NSScreen.screens.contains(where: { $0.frame.intersects(r) })
    }

    private func savedFrame(_ id: String, _ k: WidgetKind) -> NSRect? {
        if let s = defaults.string(forKey: "frame.\(id)") {
            let r = NSRectFromString(s)
            if r.width >= 40, r.height >= 40, onScreen(r) { return r }
        }
        // Older versions saved only the position.
        if let s = defaults.string(forKey: "origin.\(id)") {
            let r = NSRect(origin: NSPointFromString(s), size: k.size)
            if onScreen(r) { return r }
        }
        return nil
    }

    private func saveFrame(_ id: String, _ r: NSRect, free: Bool) {
        defaults.set(NSStringFromRect(r), forKey: "frame.\(id)")
        defaults.set(free, forKey: "free.\(id)")
        defaults.removeObject(forKey: "origin.\(id)")
    }

    private func forgetFrame(_ id: String) {
        for prefix in ["frame.", "free.", "origin."] { defaults.removeObject(forKey: prefix + id) }
    }

    private func applyEditMode(_ on: Bool) {
        if on { ghost.prepare(level: editLevel) } else { ghost.teardown() }
        if on { showGallery() } else { gallery?.hide() }
        for (id, w) in windows {
            w.level = level(editing: on)
            overlays[id]?.isHidden = !on
            if let cv = w.contentView { w.invalidateCursorRects(for: cv) }
        }
    }

    private func resetPositions() {
        for (id, w) in windows {
            forgetFrame(id)
            if let k = kinds[id] { animateWindow(w, to: defaultFrame(k), duration: 0.45) }
        }
    }

    // MARK: Adding, removing, styling

    private func showGallery() {
        if gallery == nil {
            gallery = GalleryPanel(state: state, actions: GalleryActions(
                preview: { [unowned self] k in self.galleryPreview(k) },
                dragChanged: { [unowned self] k in self.galleryDragChanged(k) },
                dragEnded: { [unowned self] k in self.galleryDragEnded(k) },
                click: { [unowned self] k in self.addToFreeSpot(k) },
                done: { [unowned self] in self.state.editMode = false }))
        }
        gallery?.show(level: NSWindow.Level(rawValue: editLevel.rawValue + 1))
    }

    private func isOverGallery() -> Bool { gallery?.contains(NSEvent.mouseLocation) ?? false }

    /// Live feedback while a widget is being dragged (from the desktop or out of the gallery).
    private func dropFeedback(_ id: String, _ k: WidgetKind, _ w: NSWindow, _ f: NSRect, allowRemove: Bool) {
        // The sidebar steps aside (to the other side of the screen) when a dragged widget runs into it.
        // A widget fresh out of the gallery has to clear the sidebar once before that kicks in.
        if let g = gallery, g.isShown {
            let sidebar = g.restingFrame
            if dodgeDragID != id {
                dodgeDragID = id
                dodgeArmed = !f.intersects(sidebar)
            }
            if !dodgeArmed && !f.intersects(sidebar) { dodgeArmed = true }
            if dodgeArmed && f.intersects(sidebar) { g.switchSide() }
        }
        if allowRemove && !dodgeArmed && isOverGallery() {
            ghost.hide()
            if w.alphaValue > 0.5 { NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; w.animator().alphaValue = 0.45 } }
            return
        }
        if w.alphaValue < 0.99 { NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; w.animator().alphaValue = 1 } }
        if settings.freeEdit { ghost.hide() } else { ghost.show(Grid.snap(f, fine: k.isFine)) }
    }

    private func finishDrop(_ id: String, _ k: WidgetKind, _ w: NSWindow, _ f: NSRect, allowRemove: Bool) {
        ghost.hide()
        let armed = dodgeArmed
        dodgeDragID = nil
        dodgeArmed = false
        // Dropping back on the sidebar cancels a drag that never left it.
        if allowRemove && !armed && isOverGallery() { removeWidget(id); return }
        w.alphaValue = 1
        if settings.freeEdit {
            saveFrame(id, f, free: true)
        } else {
            let target = Grid.snap(f, fine: k.isFine)
            animateWindow(w, to: target)
            saveFrame(id, target, free: false)
        }
    }

    /// Dragging out of the gallery always makes a new copy, so the same widget can be added many times.
    private func galleryDragChanged(_ k: WidgetKind) {
        let m = NSEvent.mouseLocation
        if state.draggingFromGallery != k || galleryDragID == nil {
            state.draggingFromGallery = k
            let inst = settings.newInstance(k)
            galleryDragID = inst.id
            let size = defaultFrame(k).size
            galleryDragOffset = NSPoint(x: size.width / 2, y: size.height / 2)
            buildWindow(inst, frame: NSRect(x: m.x - size.width / 2, y: m.y - size.height / 2,
                                            width: size.width, height: size.height))
            settings.instances.append(inst)
        }
        guard let id = galleryDragID, let w = windows[id] else { return }
        let f = NSRect(origin: NSPoint(x: m.x - galleryDragOffset.x, y: m.y - galleryDragOffset.y), size: w.frame.size)
        w.setFrame(f, display: true)
        dropFeedback(id, k, w, f, allowRemove: true)
    }

    private func galleryDragEnded(_ k: WidgetKind) {
        state.draggingFromGallery = nil
        guard let id = galleryDragID else { return }
        galleryDragID = nil
        guard let w = windows[id] else { return }
        finishDrop(id, k, w, w.frame, allowRemove: true)
    }

    /// Click in the gallery: pop a new copy into the first free grid slot.
    private func addToFreeSpot(_ k: WidgetKind) {
        let (_, _, cols, rows) = k.defaultSlot
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
        var target = defaultFrame(k)
        search: for row in 0..<24 {
            for col in 0..<32 {
                let f = Grid.frame(col: col, row: row, cols: cols, rows: rows, fine: k.isFine)
                guard vf.contains(f) else { continue }
                let blocked = windows.values.contains { $0.frame.insetBy(dx: 2, dy: 2).intersects(f) }
                    || (gallery?.restingFrame.intersects(f) ?? false)
                if !blocked { target = f; break search }
            }
        }
        let inst = settings.newInstance(k)
        let start = target.insetBy(dx: target.width * 0.08, dy: target.height * 0.08)
        buildWindow(inst, frame: start)
        settings.instances.append(inst)
        if let w = windows[inst.id] {
            w.alphaValue = 0
            animateWindow(w, to: target, duration: 0.3)
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.25; w.animator().alphaValue = 1 }
        }
        saveFrame(inst.id, target, free: false)
    }

    /// Shrink-and-fade, then take it off the desktop.
    private func removeWidget(_ id: String) {
        guard let w = windows[id] else { settings.removeInstance(id); return }
        overlays[id]?.isHidden = true
        let f = w.frame
        animateWindow(w, to: f.insetBy(dx: f.width * 0.25, dy: f.height * 0.25), duration: 0.22)
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.22
            w.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            WindowAnimator.shared.cancel(w)
            self.removeWindow(id)
            self.forgetFrame(id)
            self.settings.removeInstance(id)
        })
    }

    private func styleItems(_ id: String, _ k: WidgetKind) -> [NSMenuItem] {
        k.styles.map { st in
            let i = NSMenuItem(title: st.name, action: #selector(pickStyle(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = [id, st.id]
            i.state = settings.style(id, k) == st.id ? .on : .off
            return i
        }
    }

    /// Right-click menu on a widget (outside edit mode).
    private func contextMenu(_ id: String) -> NSMenu? {
        guard !state.editMode, let k = kinds[id] else { return nil }
        let menu = NSMenu()
        let header = NSMenuItem(title: k.title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(item("Edit Mode", #selector(toggleEdit)))
        if k.styles.count > 1 {
            let styleItem = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            styleItems(id, k).forEach { sub.addItem($0) }
            styleItem.submenu = sub
            menu.addItem(styleItem)
        }
        menu.addItem(.separator())
        let remove = item("Remove Widget", #selector(removeFromMenu(_:)))
        remove.representedObject = id
        menu.addItem(remove)
        return menu
    }

    @objc private func removeFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        removeWidget(id)
    }

    private func showStyleMenu(_ id: String, from view: NSView) {
        guard let k = kinds[id] else { return }
        let menu = NSMenu()
        let header = NSMenuItem(title: k.title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        styleItems(id, k).forEach { menu.addItem($0) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }

    @objc private func pickStyle(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        withAnimation(.easeInOut(duration: 0.3)) { settings.setStyle(pair[0], pair[1]) }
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
        for (id, w) in windows where !onScreen(w.frame) {
            if let k = kinds[id] { w.setFrame(defaultFrame(k), display: true) }
        }
    }
}
