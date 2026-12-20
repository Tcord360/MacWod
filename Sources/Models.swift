import AppKit
import Combine
import CoreLocation
import IOKit.ps

// MARK: - Clock

final class ClockModel: ObservableObject {
    @Published var now = Date()
    private var timer: Timer?

    func start() {
        schedule()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(tick), name: .NSCalendarDayChanged, object: nil)
        nc.addObserver(self, selector: #selector(tick), name: .NSSystemClockDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(tick),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func schedule() {
        timer?.invalidate()
        // Fire at the start of the next minute, then every minute.
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(second: 0),
                                             matchingPolicy: .nextTime) ?? Date().addingTimeInterval(60)
        let t = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in self?.now = Date() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc func tick() {
        DispatchQueue.main.async { self.now = Date(); self.schedule() }
    }
}

// MARK: - Battery

struct BatteryDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let percent: Int
    let charging: Bool
}

final class BatteryModel: ObservableObject {
    @Published var level: Double = 0        // 0...1, this Mac
    @Published var percent: Int? = nil      // nil = no internal battery
    @Published var charging = false
    @Published var pluggedIn = false
    /// This Mac first (if it has a battery), then connected Bluetooth devices.
    @Published var devices: [BatteryDevice] = []
    private var bluetooth: [BatteryDevice] = []
    private var timer: Timer?
    private var btTimer: Timer?
    private let btQueue = DispatchQueue(label: "macwod.bt-battery", qos: .utility)

    func start() {
        read()
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.read() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        readBluetooth()
        let bt = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.readBluetooth() }
        bt.tolerance = 10
        RunLoop.main.add(bt, forMode: .common)
        btTimer = bt
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(readNow),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc func readNow() { read(); readBluetooth() }

    func read() {
        defer { publishDevices() }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            percent = nil
            return
        }
        var found = false
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            guard (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let pct = max > 0 ? Int((Double(cur) / Double(max) * 100).rounded()) : cur
            percent = min(100, Swift.max(0, pct))
            level = Double(percent ?? 0) / 100
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            pluggedIn = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            found = true
            break
        }
        if !found { percent = nil }
    }

    private func publishDevices() {
        var all: [BatteryDevice] = []
        if let p = percent {
            all.append(BatteryDevice(id: "mac", name: Host.current().localizedName ?? "Mac",
                                     symbol: "laptopcomputer", percent: p, charging: charging || pluggedIn))
        }
        all += bluetooth
        if all != devices { devices = all }
    }

    /// Connected Bluetooth devices that report a battery (Magic Mouse/Keyboard/Trackpad, AirPods, …).
    private func readBluetooth() {
        btQueue.async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "basic"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let found = Self.parseBluetooth(data)
            DispatchQueue.main.async {
                self?.bluetooth = found
                self?.publishDevices()
            }
        }
    }

    private static func pct(_ v: Any?) -> Int? {
        guard let s = v as? String else { return nil }
        return Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
    }

    static func parseBluetooth(_ data: Data) -> [BatteryDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var out: [BatteryDevice] = []
        for sec in sections {
            for entry in sec["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let d = value as? [String: Any] else { continue }
                    let left = pct(d["device_batteryLevelLeft"])
                    let right = pct(d["device_batteryLevelRight"])
                    let main = pct(d["device_batteryLevelMain"]) ?? pct(d["device_batteryLevel"])
                    let lr = [left, right].compactMap { $0 }
                    guard let level = lr.isEmpty ? main : lr.min() else { continue }
                    let type = (d["device_minorType"] as? String ?? "").lowercased()
                    out.append(BatteryDevice(id: (d["device_address"] as? String) ?? name, name: name,
                                             symbol: symbol(name: name, type: type), percent: level, charging: false))
                }
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    private static func symbol(name: String, type: String) -> String {
        let n = name.lowercased()
        func pick(_ names: String...) -> String {
            names.first(where: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }) ?? "dot.radiowaves.left.and.right"
        }
        if n.contains("airpods max") { return pick("airpodsmax", "headphones") }
        if n.contains("airpods pro") { return pick("airpodspro", "airpods", "headphones") }
        if n.contains("airpods") { return pick("airpods", "headphones") }
        if n.contains("beats") || type.contains("headphone") || type.contains("headset") { return pick("headphones") }
        if n.contains("trackpad") || type.contains("trackpad") { return pick("rectangle.and.hand.point.up.left.fill", "hand.point.up.left") }
        if n.contains("keyboard") || type.contains("keyboard") { return pick("keyboard") }
        if n.contains("mouse") || type.contains("mouse") { return pick("magicmouse", "computermouse") }
        if n.contains("pencil") { return pick("applepencil") }
        if type.contains("speaker") { return pick("hifispeaker") }
        if type.contains("gamepad") || type.contains("controller") { return pick("gamecontroller") }
        return pick("dot.radiowaves.left.and.right")
    }
}

// MARK: - Weather

struct HourForecast: Identifiable {
    let id: Int
    let label: String
    let symbol: String
    let temp: Int
}

enum WeatherCode {
    static func symbol(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63: return "cloud.rain.fill"
        case 65: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 80, 81, 82: return isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func text(_ code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "Sunny" : "Clear"
        case 1: return isDay ? "Mostly Sunny" : "Mostly Clear"
        case 2: return "Partly Cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 56, 57: return "Freezing Drizzle"
        case 61, 63: return "Rain"
        case 65: return "Heavy Rain"
        case 66, 67: return "Freezing Rain"
        case 71, 73, 77: return "Snow"
        case 75: return "Heavy Snow"
        case 80, 81: return "Showers"
        case 82: return "Heavy Showers"
        case 85, 86: return "Snow Showers"
        case 95, 96, 99: return "Thunderstorms"
        default: return "—"
        }
    }
}

private struct OMResponse: Decodable {
    struct Current: Decodable {
        let time: Int
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int
    }
    struct Hourly: Decodable {
        let time: [Int]
        let temperature_2m: [Double?]
        let weather_code: [Int?]
        let is_day: [Int?]
    }
    struct Daily: Decodable {
        let time: [Int]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
    }
    let utc_offset_seconds: Int
    let current: Current
    let hourly: Hourly
    let daily: Daily
}

private struct GeoResponse: Decodable {
    struct Result: Decodable { let name: String; let latitude: Double; let longitude: Double }
    let results: [Result]?
}

final class WeatherModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var place = "Weather"
    @Published var temp: Int? = nil
    @Published var symbol = "cloud.fill"
    @Published var condition = ""
    @Published var high: Int? = nil
    @Published var low: Int? = nil
    @Published var hours: [HourForecast] = []
    @Published var usingCurrentLocation = true
    @Published var lastUpdated: Date? = nil
    @Published var lastError = false
    private var settingsSub: AnyCancellable?
    private var retry: DispatchWorkItem?

    private let lm = CLLocationManager()
    private var coord: CLLocationCoordinate2D?
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    // Fallback if location access is refused and no city was set.
    private let fallback = (name: "Harmelen", lat: 52.0897, lon: 4.9625)

    func start() {
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyKilometer
        if let name = defaults.string(forKey: "manualCity"),
           defaults.object(forKey: "manualLat") != nil {
            usingCurrentLocation = false
            place = name
            coord = CLLocationCoordinate2D(latitude: defaults.double(forKey: "manualLat"),
                                           longitude: defaults.double(forKey: "manualLon"))
            refresh()
        } else {
            useCurrentLocation()
        }
        scheduleTimer(seconds: AppSettings.shared.refreshSeconds)
        // Re-schedule whenever the refresh slider changes.
        settingsSub = AppSettings.shared.$refreshSeconds
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] secs in self?.scheduleTimer(seconds: secs) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
    }

    private func scheduleTimer(seconds: Double) {
        timer?.invalidate()
        let interval = max(AppSettings.weatherMinimumSeconds, seconds)
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.periodic() }
        t.tolerance = min(30, interval * 0.1)
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // If the data is already older than the new interval, refresh right away.
        if let last = lastUpdated, Date().timeIntervalSince(last) > interval { periodic() }
    }

    @objc private func wake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.periodic() }
    }

    private func periodic() {
        if usingCurrentLocation { requestLocation() } else { refresh() }
    }

    func useCurrentLocation() {
        usingCurrentLocation = true
        defaults.removeObject(forKey: "manualCity")
        defaults.removeObject(forKey: "manualLat")
        defaults.removeObject(forKey: "manualLon")
        requestLocation()
    }

    private func requestLocation() {
        switch lm.authorizationStatus {
        case .notDetermined:
            lm.requestWhenInUseAuthorization()
        case .denied, .restricted:
            applyFallback()
        default:
            lm.requestLocation()
        }
    }

    private func applyFallback() {
        if coord == nil {
            place = fallback.name
            coord = CLLocationCoordinate2D(latitude: fallback.lat, longitude: fallback.lon)
        }
        refresh()
    }

    func setCity(_ query: String, completion: @escaping (Bool) -> Void) {
        var comps = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        comps.queryItems = [URLQueryItem(name: "name", value: query),
                            URLQueryItem(name: "count", value: "1"),
                            URLQueryItem(name: "language", value: "en")]
        URLSession.shared.dataTask(with: comps.url!) { data, _, _ in
            let r = data.flatMap { try? JSONDecoder().decode(GeoResponse.self, from: $0) }?.results?.first
            DispatchQueue.main.async {
                guard let r = r else { completion(false); return }
                self.usingCurrentLocation = false
                self.place = r.name
                self.coord = CLLocationCoordinate2D(latitude: r.latitude, longitude: r.longitude)
                self.defaults.set(r.name, forKey: "manualCity")
                self.defaults.set(r.latitude, forKey: "manualLat")
                self.defaults.set(r.longitude, forKey: "manualLon")
                self.refresh()
                completion(true)
            }
        }.resume()
    }

    // CLLocationManagerDelegate
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard usingCurrentLocation else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: applyFallback()
        default: manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard usingCurrentLocation, let loc = locations.last else { return }
        coord = loc.coordinate
        refresh()
        CLGeocoder().reverseGeocodeLocation(loc) { [weak self] marks, _ in
            guard let self = self, let m = marks?.first else { return }
            let name = m.locality ?? m.subAdministrativeArea ?? m.administrativeArea ?? m.name
            DispatchQueue.main.async { if let name = name { self.place = name } }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        applyFallback()
    }

    func refresh() {
        guard let c = coord else { return }
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        var items = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", c.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", c.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: "2"),
        ]
        if Locale.current.usesFahrenheit {
            items.append(URLQueryItem(name: "temperature_unit", value: "fahrenheit"))
        }
        comps.queryItems = items
        URLSession.shared.dataTask(with: comps.url!) { [weak self] data, _, _ in
            guard let self = self else { return }
            guard let data = data, let r = try? JSONDecoder().decode(OMResponse.self, from: data) else {
                DispatchQueue.main.async { self.failed() }
                return
            }
            DispatchQueue.main.async {
                self.retry?.cancel()
                self.lastError = false
                self.lastUpdated = Date()
                self.apply(r)
            }
        }.resume()
    }

    /// Offline or the request failed: try again in a minute instead of waiting a full interval.
    private func failed() {
        lastError = true
        retry?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refresh() }
        retry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
    }

    private func apply(_ r: OMResponse) {
        let isDay = r.current.is_day == 1
        temp = Int(r.current.temperature_2m.rounded())
        symbol = WeatherCode.symbol(r.current.weather_code, isDay: isDay)
        condition = WeatherCode.text(r.current.weather_code, isDay: isDay)
        high = r.daily.temperature_2m_max.first.flatMap { $0 }.map { Int($0.rounded()) }
        low = r.daily.temperature_2m_min.first.flatMap { $0 }.map { Int($0.rounded()) }

        let fmt = DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: r.utc_offset_seconds)
        let template = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Locale.current) ?? "HH"
        fmt.dateFormat = template.contains("a") ? "ha" : "HH"

        let nowTs = Int(Date().timeIntervalSince1970)
        var out: [HourForecast] = []
        for (i, t) in r.hourly.time.enumerated() where t > nowTs {
            guard let tv = r.hourly.temperature_2m[i], let code = r.hourly.weather_code[i] else { continue }
            let day = (r.hourly.is_day[i] ?? 1) == 1
            out.append(HourForecast(id: t, label: fmt.string(from: Date(timeIntervalSince1970: TimeInterval(t))),
                                    symbol: WeatherCode.symbol(code, isDay: day), temp: Int(tv.rounded())))
            if out.count == 6 { break }
        }
        hours = out
    }
}

extension Locale {
    var usesFahrenheit: Bool {
        measurementSystem == .us
    }
}
