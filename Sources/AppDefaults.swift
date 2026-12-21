import Foundation

/// Where MacWod keeps its settings.
///
/// The app uses its own preferences. The MacMod's plug-in (see macmod/) points `store` at
/// MacWod's preferences file, so the app and the plug-in share one set of settings.
enum AppDefaults {
    static var store: UserDefaults = .standard
}
