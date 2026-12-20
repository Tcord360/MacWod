import AppKit
import Combine

/// All user preferences, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    /// Private NSGlassEffectView variants (macOS 26). 4 = "widgets", what Apple's desktop widgets use.
    static let glassVariants: [(id: Int, name: String)] = [
        (4, "Widgets (native Apple widget glass)"),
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
    /// Stops macOS from switching the glass to its flat, frosted "inactive window" look.
    @Published var keepGlassActive: Bool { didSet { d.set(keepGlassActive, forKey: "keepGlassActive") } }
    /// -0.3 (lighter) … 0 (none) … 0.4 (darker)
    @Published var tint: Double { didSet { d.set(tint, forKey: "tint") } }
    @Published var cornerRadius: Double { didSet { d.set(cornerRadius, forKey: "cornerRadius") } }
    @Published var textShadow: Bool { didSet { d.set(textShadow, forKey: "textShadow") } }

    /// How often the weather widget fetches new data, in minutes.
    @Published var weatherRefreshMinutes: Double { didSet { d.set(weatherRefreshMinutes, forKey: "weatherRefreshMinutes") } }
    /// Slider stops, in seconds.
    static let weatherSteps: [Double] = [1, 2, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180].map { $0 * 60 }
    static let liveSteps: [Double] = [0.5, 1, 2, 3, 5, 10, 15, 30, 60, 120, 300]

    /// Edit without snapping to the widget grid.
    @Published var freeEdit: Bool { didSet { d.set(freeEdit, forKey: "freeEdit") } }
    @Published var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    /// Which widgets are on the desktop (WidgetKind raw values).
    @Published var visible: Set<String> { didSet { d.set(Array(visible), forKey: "visibleWidgets") } }

    // Refresh intervals, in seconds (weather in minutes).
    @Published var connectivityRefreshSeconds: Double { didSet { d.set(connectivityRefreshSeconds, forKey: "connectivityRefreshSeconds") } }
    @Published var mediaRefreshSeconds: Double { didSet { d.set(mediaRefreshSeconds, forKey: "mediaRefreshSeconds") } }
    @Published var levelsRefreshSeconds: Double { didSet { d.set(levelsRefreshSeconds, forKey: "levelsRefreshSeconds") } }

    private init() {
        glassVariant = d.object(forKey: "glassVariant") as? Int ?? 4
        keepGlassActive = d.object(forKey: "keepGlassActive") as? Bool ?? true
        tint = d.object(forKey: "tint") as? Double ?? 0
        cornerRadius = d.object(forKey: "cornerRadius") as? Double ?? 24
        textShadow = d.object(forKey: "textShadow") as? Bool ?? true
        weatherRefreshMinutes = d.object(forKey: "weatherRefreshMinutes") as? Double ?? 15
        freeEdit = d.bool(forKey: "freeEdit")
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if let saved = d.array(forKey: "visibleWidgets") as? [String] {
            visible = Set(saved)
        } else {
            // Migrate from the older per-widget switches; new widgets start hidden.
            let defaults = UserDefaults.standard
            visible = Set(["calendar", "battery", "weather"].filter { defaults.object(forKey: "show.\($0)") as? Bool ?? true })
        }
        connectivityRefreshSeconds = d.object(forKey: "connectivityRefreshSeconds") as? Double ?? 5
        mediaRefreshSeconds = d.object(forKey: "mediaRefreshSeconds") as? Double ?? 2
        levelsRefreshSeconds = d.object(forKey: "levelsRefreshSeconds") as? Double ?? 3
    }

    func isVisible(_ k: WidgetKind) -> Bool { visible.contains(k.rawValue) }

    func setVisible(_ k: WidgetKind, _ on: Bool) {
        if on { visible.insert(k.rawValue) } else { visible.remove(k.rawValue) }
    }

    func resetGlass() {
        glassVariant = 4
        keepGlassActive = true
        tint = 0
        cornerRadius = 24
        textShadow = true
    }
}
