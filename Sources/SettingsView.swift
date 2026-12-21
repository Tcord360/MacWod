import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var s = AppSettings.shared
    @ObservedObject var weather: WeatherModel
    @ObservedObject var state: AppState
    @ObservedObject var updater = Updater.shared
    /// Shown as a page in MacMod's Settings: no General, Updates or Quit sections (MacMod's has its own).
    var embedded = false

    @State private var city = ""
    @State private var cityError = false
    @State private var openAtLogin = false

    var body: some View {
        Form {
            Section {
                Picker("Glass style", selection: $s.glassVariant) {
                    ForEach(AppSettings.glassVariants, id: \.id) { v in
                        Text(v.name).tag(v.id)
                    }
                }
                Picker("Control Center glass", selection: $s.ccGlassVariant) {
                    Text("Control Center (Apple's)").tag(8)
                    ForEach(AppSettings.glassVariants.filter { $0.id != 8 }, id: \.id) { v in
                        Text(v.name).tag(v.id)
                    }
                }
                Toggle("Keep glass clear (no frosted inactive look)", isOn: $s.keepGlassActive)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Tint")
                        Spacer()
                        Text(tintLabel).foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: $s.tint, in: -0.3...0.4) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("Lighter").font(.caption)
                    } maximumValueLabel: {
                        Text("Darker").font(.caption)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Corner radius")
                        Spacer()
                        Text("\(Int(s.cornerRadius)) pt").foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: $s.cornerRadius, in: 10...40, step: 1)
                }
                Toggle("Soft shadow behind text", isOn: $s.textShadow)
                HStack {
                    Spacer()
                    Button("Reset Glass to Default") { s.resetGlass() }
                }
            } header: {
                Text("Glass")
            } footer: {
                if !Glass.isLiquidGlassAvailable {
                    Text("Liquid Glass needs macOS 26 Tahoe. On this Mac a blur is used instead.")
                }
            }

            Section {
                ForEach(WidgetKind.classic, id: \.self) { k in Toggle(k.title, isOn: visible(k)) }
                HStack {
                    Button(state.editMode ? "Exit Edit Mode" : "Edit Mode") { state.editMode.toggle() }
                        .keyboardShortcut("e")
                    Button("Reset Layout") { state.resetPositionsRequest += 1 }
                }
                Toggle("Free edit (ignore the grid)", isOn: $s.freeEdit)
            } header: {
                Text("Widgets")
            } footer: {
                Text("In Edit Mode, drag a widget to move it and drag its bottom-right corner to resize it. Widgets snap to Apple's widget grid unless Free edit is on. Widgets you place freely stay where they are until you move them again with Free edit off.")
            }

            Section {
                ForEach(WidgetKind.controlCenter + WidgetKind.modules, id: \.self) { k in Toggle(k.title, isOn: visible(k)) }
            } header: {
                Text("Control Center")
            } footer: {
                Text("Easiest: open Edit Mode and drag them out of the gallery. Groups or single pieces. Toggling Dark Mode asks once for permission to control System Events, and Now Playing asks once per player (Music, Spotify). Brightness works on the built-in display.")
            }

            Section {
                RefreshSlider(title: "Refresh widgets", seconds: $s.refreshSeconds, steps: AppSettings.refreshSteps)
                HStack {
                    Group {
                        if let d = weather.lastUpdated {
                            Text("Weather last updated \(d.formatted(date: .omitted, time: .shortened))")
                        } else {
                            Text("Weather not loaded yet")
                        }
                    }
                    .foregroundColor(.secondary)
                    if weather.lastError {
                        Text("· offline, retrying").foregroundColor(.orange)
                    }
                    Spacer()
                    Button("Refresh Now") { weather.refresh() }
                }
            } header: {
                Text("Refresh")
            } footer: {
                Text("One setting for every widget that refreshes: Weather, Now Playing, Wi-Fi/Bluetooth/AirDrop and Display & Sound. Your own clicks always update instantly, and hidden widgets don't refresh. Weather never asks the free weather service more than once a minute. Battery keeps its own timer.")
            }

            Section("Weather") {
                Picker("Location", selection: Binding(
                    get: { weather.usingCurrentLocation },
                    set: { useCurrent in
                        if useCurrent { weather.useCurrentLocation() }
                        else if !city.isEmpty { setCity() }
                    })) {
                    Text("Current location").tag(true)
                    Text("City").tag(false)
                }
                .pickerStyle(.segmented)
                HStack {
                    TextField("City", text: $city, prompt: Text("e.g. Harmelen"))
                        .onSubmit(setCity)
                    Button("Set", action: setCity).disabled(city.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if cityError {
                    Text("Couldn't find that city.").foregroundColor(.red).font(.caption)
                }
                Text("Showing: \(weather.place)").foregroundColor(.secondary)
            }

            if !embedded {
            Section {
                Toggle("Show icon in menu bar", isOn: $s.showMenuBarIcon)
                Toggle("Open at login", isOn: Binding(
                    get: { openAtLogin },
                    set: { setLogin($0) }))
            } header: {
                Text("General")
            } footer: {
                Text("With the menu bar icon hidden, open MacWod again (from Applications, Launchpad or Spotlight) to get back to Settings.")
            }

            Section("Updates") {
                HStack {
                    Text("Version \(updater.currentVersion)")
                    Spacer()
                    updateStatus
                }
                HStack {
                    Button("Check for Updates") { updater.check() }
                        .disabled(updater.isBusy)
                    if case .available(let b) = updater.status {
                        Button("Update to Build \(b)") { updater.install() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                Toggle("Check for updates automatically", isOn: $updater.autoCheck)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Quit MacWod") { NSApp.terminate(nil) }
                }
            }
            }
        }
        .formStyle(.grouped)
        .frame(width: embedded ? 520 : 480, height: embedded ? 640 : 760)
        .onAppear {
            city = weather.usingCurrentLocation ? "" : weather.place
            if #available(macOS 13, *) { openAtLogin = SMAppService.mainApp.status == .enabled }
        }
    }

    @ViewBuilder private var updateStatus: some View {
        switch updater.status {
        case .idle: EmptyView()
        case .checking: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }.foregroundColor(.secondary)
        case .upToDate: Label("Up to date", systemImage: "checkmark.circle.fill").foregroundColor(.green)
        case .available(let b): Label("Build \(b) available", systemImage: "arrow.down.circle.fill").foregroundColor(.accentColor)
        case .downloading: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Downloading…") }.foregroundColor(.secondary)
        case .installing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…") }.foregroundColor(.secondary)
        case .failed(let msg): Text(msg).foregroundColor(.red).font(.caption).multilineTextAlignment(.trailing)
        }
    }

    private func visible(_ k: WidgetKind) -> Binding<Bool> {
        Binding(get: { s.isVisible(k) }, set: { s.setVisible(k, $0) })
    }

    private var tintLabel: String {
        if abs(s.tint) < 0.005 { return "None" }
        return s.tint > 0 ? "Darker \(Int(s.tint * 100))%" : "Lighter \(Int(-s.tint * 100))%"
    }

    private func setCity() {
        let q = city.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        cityError = false
        weather.setCity(q) { ok in
            cityError = !ok
            if ok { city = weather.place }
        }
    }

    private func setLogin(_ on: Bool) {
        guard #available(macOS 13, *) else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Open at Login"
            a.informativeText = "Move MacWod to your Applications folder and try again.\n\n\(error.localizedDescription)"
            a.runModal()
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// A slider that snaps to sensible refresh intervals.
struct RefreshSlider: View {
    let title: String
    @Binding var seconds: Double
    let steps: [Double]

    private var index: Binding<Double> {
        Binding(
            get: {
                Double(steps.enumerated().min(by: { abs($0.element - seconds) < abs($1.element - seconds) })?.offset ?? 0)
            },
            set: { seconds = steps[min(steps.count - 1, max(0, Int($0.rounded())))] })
    }

    static func format(_ secs: Double) -> String {
        if secs < 1 { return "Twice a second" }
        if secs < 60 { return secs == 1 ? "Every second" : "Every \(Int(secs)) sec" }
        let m = Int(secs / 60)
        if m < 60 { return m == 1 ? "Every minute" : "Every \(m) min" }
        if m % 60 == 0 { return m == 60 ? "Every hour" : "Every \(m / 60) hours" }
        return "Every \(m / 60) h \(m % 60) min"
    }

    private static func short(_ secs: Double) -> String {
        secs < 60 ? "\(secs < 1 ? "½" : String(Int(secs))) s" : (secs < 3600 ? "\(Int(secs / 60)) min" : "\(Int(secs / 3600)) h")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(Self.format(seconds)).foregroundColor(.secondary).monospacedDigit()
            }
            Slider(value: index, in: 0...Double(steps.count - 1), step: 1) {
                EmptyView()
            } minimumValueLabel: {
                Text(Self.short(steps.first ?? 1)).font(.caption)
            } maximumValueLabel: {
                Text(Self.short(steps.last ?? 60)).font(.caption)
            }
        }
    }
}

/// Runtime state shared between the menu, the Settings window and the widget windows.
final class AppState: ObservableObject {
    @Published var editMode = false
    @Published var draggingFromGallery: WidgetKind? = nil
    @Published var resetPositionsRequest = 0
}
