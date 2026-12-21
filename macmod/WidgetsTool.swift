// MacWod as a MacMod's plug-in ("Desktop Widgets"): the app's own widget engine, driven by
// MacMod's instead of MacWod's AppDelegate. Built by macmod/build_module.sh.

import AppKit
import SwiftUI

@MainActor
@objc(MMWidgetsTool)
final class WidgetsTool: NSObject, MacModPlugin {
    static let id = "widgets"
    let toolID = WidgetsTool.id
    let title = "Desktop Widgets"
    let symbol = "square.grid.2x2"
    let blurb = "Clear-glass Calendar, Weather, Battery and Control Center widgets on your desktop."
    /// Widgets come off the desktop right away, but only fully stop after a restart.
    let canStopLive = false

    /// Created after the settings store is set, so it reads MacWod's settings.
    private lazy var engine: WidgetsEngine = {
        let e = WidgetsEngine()
        e.openSettingsHandler = { MainActor.assumeIsolated { ModHost.openSettings(WidgetsTool.id) } }
        return e
    }()

    override init() {
        // Share settings (widget layout, glass, weather city) with the stand-alone MacWod app.
        AppDefaults.store = UserDefaults(suiteName: "com.tcord360.macwod") ?? .standard
        super.init()
    }

    func attach(host: MacModHost) { ModHost.host = host }
    func start() { engine.start() }
    func stop() { engine.stop() }
    var statusText: String { engine.statusText }
    var needsAttention: Bool { false }
    func buildMenu(_ menu: NSMenu) { engine.buildMenu(menu) }

    func makeSettingsController() -> NSViewController {
        var view = engine.makeSettingsView()
        view.embedded = true
        return NSHostingController(rootView: view)
    }

    func settingsWindowWillClose() { engine.settingsWindowWillClose() }
}
