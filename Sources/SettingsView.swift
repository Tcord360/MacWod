import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var s = AppSettings.shared
    @ObservedObject var weather: WeatherModel
    @ObservedObject var state: AppState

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

            Section("Widgets") {
                Toggle("Calendar", isOn: $s.showCalendar)
                Toggle("Battery", isOn: $s.showBattery)
                Toggle("Weather", isOn: $s.showWeather)
                HStack {
                    Button(state.editMode ? "Done Editing" : "Edit Widget Positions") { state.editMode.toggle() }
                        .keyboardShortcut("e")
                    Button("Reset Positions") { state.resetPositionsRequest += 1 }
                }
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
                HStack {
                    Text("Showing: \(weather.place)").foregroundColor(.secondary)
                    Spacer()
                    Button("Refresh Now") { weather.refresh() }
                }
            }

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

            Section {
                HStack {
                    Spacer()
                    Button("Quit MacWod") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 640)
        .onAppear {
            city = weather.usingCurrentLocation ? "" : weather.place
            if #available(macOS 13, *) { openAtLogin = SMAppService.mainApp.status == .enabled }
        }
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

/// Runtime state shared between the menu, the Settings window and the widget windows.
final class AppState: ObservableObject {
    @Published var editMode = false
    @Published var resetPositionsRequest = 0
}
