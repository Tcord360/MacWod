import AppKit
import Combine

/// All user preferences, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    /// Private NSGlassEffectView variants (macOS 26). 4 = "widgets", what Apple's desktop widgets use.
    static let glassVariants: [(id: Int, name: String)] = [
        (4, "Widgets (Apple's widget glass)"),
        (1, "Clear"),
        (0, "Regular"),
        (9, "Notification Center"),
        (8, "Control Center"),
        (2, "Dock"),
        (3, "App Icons"),
        (11, "Bubbles"),
        (16, "Sidebar"),
        (19, "Control"),
    ]

    @Published var glassVariant: Int { didSet { d.set(glassVariant, forKey: "glassVariant") } }
    /// Glass for the Control Center pieces. 8 = Apple's own Control Center glass.
    @Published var ccGlassVariant: Int { didSet { d.set(ccGlassVariant, forKey: "ccGlassVariant") } }
    /// Stops macOS from switching the glass to its flat, frosted "inactive window" look.
    @Published var keepGlassActive: Bool { didSet { d.set(keepGlassActive, forKey: "keepGlassActive") } }
    /// -0.3 (lighter) … 0 (none) … 0.4 (darker)
    @Published var tint: Double { didSet { d.set(tint, forKey: "tint") } }
    @Published var cornerRadius: Double { didSet { d.set(cornerRadius, forKey: "cornerRadius") } }
    @Published var textShadow: Bool { didSet { d.set(textShadow, forKey: "textShadow") } }

    /// How often the weather widget fetches new data, in minutes.
    /// One refresh interval (seconds) for every widget that polls, except battery.
    @Published var refreshSeconds: Double { didSet { d.set(refreshSeconds, forKey: "refreshSeconds") } }
    /// Slider stops, in seconds.
    static let refreshSteps: [Double] = [0.5, 1, 2, 3, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800]
    /// The weather service is free; never ask it more than once a minute.
    static let weatherMinimumSeconds: Double = 60

    /// Edit without snapping to the widget grid.
    @Published var freeEdit: Bool { didSet { d.set(freeEdit, forKey: "freeEdit") } }
    @Published var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    /// Chosen look per widget (WidgetKind raw value → style id).
    @Published var styles: [String: String] { didSet { d.set(styles, forKey: "widgetStyles") } }

    func style(_ k: WidgetKind) -> String { styles[k.rawValue] ?? k.styles[0].id }
    func setStyle(_ k: WidgetKind, _ id: String) { styles[k.rawValue] = id }

    /// Which widgets are on the desktop (WidgetKind raw values).
    @Published var visible: Set<String> { didSet { d.set(Array(visible), forKey: "visibleWidgets") } }

    // Refresh intervals, in seconds (weather in minutes).

    private init() {
        glassVariant = d.object(forKey: "glassVariant") as? Int ?? 4
        ccGlassVariant = d.object(forKey: "ccGlassVariant") as? Int ?? 8
        keepGlassActive = d.object(forKey: "keepGlassActive") as? Bool ?? true
        tint = d.object(forKey: "tint") as? Double ?? 0
        cornerRadius = d.object(forKey: "cornerRadius") as? Double ?? 24
        textShadow = d.object(forKey: "textShadow") as? Bool ?? true
        styles = d.dictionary(forKey: "widgetStyles") as? [String: String] ?? [:]
        refreshSeconds = d.object(forKey: "refreshSeconds") as? Double ?? 5
        freeEdit = d.bool(forKey: "freeEdit")
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if let saved = d.array(forKey: "visibleWidgets") as? [String] {
            visible = Set(saved)
        } else {
            // Migrate from the older per-widget switches; new widgets start hidden.
            let defaults = UserDefaults.standard
            visible = Set(["calendar", "battery", "weather"].filter { defaults.object(forKey: "show.\($0)") as? Bool ?? true })
        }
    }

    func isVisible(_ k: WidgetKind) -> Bool { visible.contains(k.rawValue) }

    func setVisible(_ k: WidgetKind, _ on: Bool) {
        if on { visible.insert(k.rawValue) } else { visible.remove(k.rawValue) }
    }

    func resetGlass() {
        glassVariant = 4
        ccGlassVariant = 8
        keepGlassActive = true
        tint = 0
        cornerRadius = 24
        textShadow = true
    }
}
