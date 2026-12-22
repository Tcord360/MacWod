import AppKit
import Combine

/// One widget on the desktop. Older single-copy widgets keep their kind name as id,
/// so their saved position and look carry over.
struct WidgetInstance: Codable, Hashable, Identifiable {
    let id: String
    let kind: WidgetKind
}

/// All user preferences, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = AppDefaults.store

    /// The "Clear" choice. Glass.swift picks the variant that is really see-through on this macOS.
    static let clearGlass = 1
    /// Private NSGlassEffectView variants (macOS 26). 4 = "widgets", what Apple's desktop widgets use.
    static let glassVariants: [(id: Int, name: String)] = [
        (clearGlass, "Clear"),
        (4, "Widgets (Apple's widget glass)"),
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

    func style(_ id: String, _ k: WidgetKind) -> String { styles[id] ?? k.styles[0].id }
    func setStyle(_ id: String, _ value: String) { styles[id] = value }

    /// Every widget on the desktop, in the order they were added.
    @Published var instances: [WidgetInstance] {
        didSet { if let data = try? JSONEncoder().encode(instances) { d.set(data, forKey: "widgetInstances") } }
    }

    // Refresh intervals, in seconds (weather in minutes).

    private init() {
        // "Widgets" was the default until macOS 27 gave it a heavy blur; move that default to Clear once.
        let savedGlass = d.object(forKey: "glassVariant") as? Int
        glassVariant = savedGlass == 4 && !d.bool(forKey: "clearIsDefault") ? Self.clearGlass : savedGlass ?? Self.clearGlass
        ccGlassVariant = d.object(forKey: "ccGlassVariant") as? Int ?? 8
        keepGlassActive = d.object(forKey: "keepGlassActive") as? Bool ?? true
        tint = d.object(forKey: "tint") as? Double ?? 0
        cornerRadius = d.object(forKey: "cornerRadius") as? Double ?? 24
        textShadow = d.object(forKey: "textShadow") as? Bool ?? true
        styles = d.dictionary(forKey: "widgetStyles") as? [String: String] ?? [:]
        refreshSeconds = d.object(forKey: "refreshSeconds") as? Double ?? 5
        freeEdit = d.bool(forKey: "freeEdit")
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if let data = d.data(forKey: "widgetInstances"),
           let saved = try? JSONDecoder().decode([WidgetInstance].self, from: data) {
            instances = saved
        } else {
            // Migrate from one-of-each: keep the kind name as the id so frames and looks carry over.
            let defaults = AppDefaults.store
            let names: [String] = (defaults.array(forKey: "visibleWidgets") as? [String])
                ?? ["calendar", "battery", "weather"].filter { defaults.object(forKey: "show.\($0)") as? Bool ?? true }
            instances = WidgetKind.allCases.filter { names.contains($0.rawValue) }
                .map { WidgetInstance(id: $0.rawValue, kind: $0) }
        }
    }

    /// Writes the one-time move to Clear (property observers don't run in init).
    func saveMigration() {
        guard !d.bool(forKey: "clearIsDefault") else { return }
        d.set(glassVariant, forKey: "glassVariant")
        d.set(true, forKey: "clearIsDefault")
    }

    func isVisible(_ k: WidgetKind) -> Bool { instances.contains { $0.kind == k } }
    func anyVisible(_ ks: [WidgetKind]) -> Bool { instances.contains { ks.contains($0.kind) } }
    func count(_ k: WidgetKind) -> Int { instances.filter { $0.kind == k }.count }

    /// Settings switch: on adds one if there is none, off removes every copy.
    func setVisible(_ k: WidgetKind, _ on: Bool) {
        if on { if !isVisible(k) { instances.append(newInstance(k)) } }
        else { instances.removeAll { $0.kind == k } }
    }

    func newInstance(_ k: WidgetKind) -> WidgetInstance {
        let taken = Set(instances.map { $0.id })
        let id = taken.contains(k.rawValue) ? "\(k.rawValue)-\(UUID().uuidString.prefix(8))" : k.rawValue
        return WidgetInstance(id: id, kind: k)
    }

    func removeInstance(_ id: String) {
        instances.removeAll { $0.id == id }
        styles[id] = nil
    }

    func resetGlass() {
        glassVariant = Self.clearGlass
        ccGlassVariant = 8
        keepGlassActive = true
        tint = 0
        cornerRadius = 24
        textShadow = true
    }
}
