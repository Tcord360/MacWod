import AppKit
import SwiftUI
import Combine

/// The MacWod app: menu bar icon, Settings window and updates. The widgets themselves are run by
/// WidgetsEngine (shared with the MacMod's plug-in).
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let engine = WidgetsEngine()
    private let settings = AppSettings.shared
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine.openSettingsHandler = { [weak self] in self?.openSettings() }
        engine.start()
        updateStatusItem()
        settings.$showMenuBarIcon.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateStatusItem() }.store(in: &bag)
        Updater.shared.startAutomaticChecks()

        // First launch with the icon hidden would leave no way in, so show Settings then.
        if !settings.showMenuBarIcon { openSettings() }
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) brings up Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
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
        engine.addEditItems(to: menu)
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
            let host = NSHostingController(rootView: SettingsView(weather: engine.weatherModel, state: engine.appState))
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
        engine.settingsWindowWillClose()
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
}
