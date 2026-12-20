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
    static let refreshSteps: [Double] = [1, 2, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180]

    /// Edit without snapping to the widget grid.
    @Published var freeEdit: Bool { didSet { d.set(freeEdit, forKey: "freeEdit") } }
    @Published var showMenuBarIcon: Bool { didSet { d.set(showMenuBarIcon, forKey: "showMenuBarIcon") } }
    @Published var showCalendar: Bool { didSet { d.set(showCalendar, forKey: "show.calendar") } }
    @Published var showBattery: Bool { didSet { d.set(showBattery, forKey: "show.battery") } }
    @Published var showWeather: Bool { didSet { d.set(showWeather, forKey: "show.weather") } }

    private init() {
        glassVariant = d.object(forKey: "glassVariant") as? Int ?? 4
        keepGlassActive = d.object(forKey: "keepGlassActive") as? Bool ?? true
        tint = d.object(forKey: "tint") as? Double ?? 0
        cornerRadius = d.object(forKey: "cornerRadius") as? Double ?? 24
        textShadow = d.object(forKey: "textShadow") as? Bool ?? true
        weatherRefreshMinutes = d.object(forKey: "weatherRefreshMinutes") as? Double ?? 15
        freeEdit = d.bool(forKey: "freeEdit")
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? true
        showCalendar = d.object(forKey: "show.calendar") as? Bool ?? true
        showBattery = d.object(forKey: "show.battery") as? Bool ?? true
        showWeather = d.object(forKey: "show.weather") as? Bool ?? true
    }

    func isVisible(_ k: WidgetKind) -> Bool {
        switch k {
        case .calendar: return showCalendar
        case .battery: return showBattery
        case .weather: return showWeather
        }
    }

    func resetGlass() {
        glassVariant = 4
        keepGlassActive = true
        tint = 0
        cornerRadius = 24
        textShadow = true
    }
}
