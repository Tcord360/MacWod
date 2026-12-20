import AppKit
import Combine
import CoreWLAN
import CoreAudio
import AudioToolbox
import IOKit.pwr_mgt

struct NowPlaying: Equatable {
    var app: String? = nil          // "Music" / "Spotify"
    var title: String? = nil
    var artist: String? = nil
    var isPlaying = false
    var artworkKey: String? = nil   // changes when the track changes
}

/// Reads and changes system state for the Control Center widgets. Each group polls on its
/// own interval (set in Settings → Refresh), and only while one of its widgets is shown.
final class SystemControls: ObservableObject {
    static let shared = SystemControls()

    @Published var wifiAvailable = false
    @Published var wifiOn = false
    @Published var ssid: String? = nil
    @Published var bluetoothAvailable = false
    @Published var bluetoothOn = false
    @Published var airDropMode = "Contacts Only"
    @Published var brightness: Double? = nil      // nil = can't control (external display)
    @Published var volume: Double = 0.5
    @Published var muted = false
    @Published var darkMode = false
    @Published var keepAwake = false
    @Published var nowPlaying = NowPlaying()
    @Published var artwork: NSImage? = nil

    private var timers: [String: Timer] = [:]
    private var subs = Set<AnyCancellable>()
    private let scriptQueue = DispatchQueue(label: "macwod.applescript")
    private var assertionID: IOPMAssertionID = 0
    private var lastSetVolume = Date.distantPast
    private var lastSetBrightness = Date.distantPast

    func start() {
        let s = AppSettings.shared
        bind("connectivity", s.$refreshSeconds) { [weak self] in
            guard s.anyVisible([.connectivity, .wifi, .bluetooth, .airdrop]) else { return }
            self?.refreshConnectivity()
        }
        bind("levels", s.$refreshSeconds) { [weak self] in
            guard s.anyVisible([.sliders, .display, .sound]) else { return }
            self?.refreshLevels()
        }
        bind("media", s.$refreshSeconds) { [weak self] in
            guard s.isVisible(.nowPlaying) else { return }
            self?.refreshMedia()
        }
        darkMode = Self.readDarkMode()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in self?.darkMode = Self.readDarkMode() }

        // Refresh right away when a widget gets turned on.
        s.$instances.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.refreshAll() }
        }.store(in: &subs)
    }

    func refreshAll() {
        let s = AppSettings.shared
        if s.anyVisible([.connectivity, .wifi, .bluetooth, .airdrop]) { refreshConnectivity() }
        if s.anyVisible([.sliders, .display, .sound]) { refreshLevels() }
        if s.isVisible(.nowPlaying) { refreshMedia() }
    }

    private func bind(_ key: String, _ pub: Published<Double>.Publisher, _ action: @escaping () -> Void) {
        pub.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] secs in
            guard let self = self else { return }
            self.timers[key]?.invalidate()
            let interval = max(0.5, secs)
            let t = Timer(timeInterval: interval, repeats: true) { _ in action() }
            t.tolerance = interval * 0.1
            RunLoop.main.add(t, forMode: .common)
            self.timers[key] = t
            action()
        }.store(in: &subs)
    }

    // MARK: Wi-Fi / Bluetooth / AirDrop

    func refreshConnectivity() {
        if let i = CWWiFiClient.shared().interface() {
            wifiAvailable = true
            wifiOn = i.powerOn()
            ssid = i.ssid()
        } else {
            wifiAvailable = false
        }
        if let state = Bluetooth.powerState() {
            bluetoothAvailable = true
            bluetoothOn = state
        } else {
            bluetoothAvailable = false
        }
        airDropMode = Self.readAirDropMode()
    }

    func toggleWiFi() {
        guard let i = CWWiFiClient.shared().interface() else { return openSettings("com.apple.wifi-settings-extension") }
        do { try i.setPower(!i.powerOn()) } catch { openSettings("com.apple.wifi-settings-extension") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.refreshConnectivity() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.refreshConnectivity() }
    }

    func toggleBluetooth() {
        if !Bluetooth.setPower(!bluetoothOn) { openSettings("com.apple.BluetoothSettings") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.refreshConnectivity() }
    }

    func openAirDrop() {
        let app = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app")
        if FileManager.default.fileExists(atPath: app.path) {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        } else {
            openSettings("com.apple.AirDrop-Handoff-Settings.extension")
        }
    }

    private static func readAirDropMode() -> String {
        let v = CFPreferencesCopyAppValue("DiscoverableMode" as CFString, "com.apple.sharingd" as CFString) as? String
        switch v {
        case "Everyone": return "Everyone"
        case "Off": return "Receiving Off"
        default: return "Contacts Only"
        }
    }

    func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:\(pane)") { NSWorkspace.shared.open(url) }
    }

    // MARK: Display & Sound

    func refreshLevels() {
        if Date().timeIntervalSince(lastSetBrightness) > 1 { brightness = Display.brightness() }
        if Date().timeIntervalSince(lastSetVolume) > 1 {
            if let v = Audio.volume() { volume = Double(v) }
            muted = Audio.muted() ?? false
        }
    }

    func setBrightness(_ v: Double) {
        lastSetBrightness = Date()
        brightness = v
        Display.setBrightness(Float(v))
    }

    func setVolume(_ v: Double) {
        lastSetVolume = Date()
        volume = v
        Audio.setVolume(Float(v))
        if muted && v > 0 { Audio.setMuted(false); muted = false }
    }

    func toggleMute() {
        Audio.setMuted(!muted)
        muted = Audio.muted() ?? !muted
    }

    // MARK: Toggles

    private static func readDarkMode() -> Bool {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark"
    }

    func toggleDarkMode() {
        darkMode.toggle()
        runScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
    }

    func toggleKeepAwake() {
        if keepAwake {
            IOPMAssertionRelease(assertionID)
            keepAwake = false
        } else {
            let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                "MacWod Keep Awake" as CFString, &assertionID)
            keepAwake = r == kIOReturnSuccess
        }
    }

    func screenshot() {
        let app = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    func lockScreen() {
        typealias Lock = @convention(c) () -> Int32
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
           let sym = dlsym(h, "SACLockScreenImmediate") {
            _ = unsafeBitCast(sym, to: Lock.self)()
        } else {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["displaysleepnow"]
            try? p.run()
        }
    }

    // MARK: Now Playing (Music & Spotify via AppleScript)

    private static let players: [(bundle: String, name: String)] = [
        ("com.spotify.client", "Spotify"),
        ("com.apple.Music", "Music"),
    ]

    func refreshMedia() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        // Only talk to players that are already open, so we never launch one.
        let candidates = Self.players.filter { running.contains($0.bundle) }.map { $0.name }
        guard !candidates.isEmpty else {
            if nowPlaying != NowPlaying() { nowPlaying = NowPlaying(); artwork = nil }
            return
        }
        scriptQueue.async { [weak self] in
            guard let self = self else { return }
            var best: (NowPlaying, String?)? = nil
            for app in candidates {
                guard let r = self.query(app) else { continue }
                if r.0.isPlaying { best = r; break }
                if best == nil { best = r }
            }
            DispatchQueue.main.async {
                let np = best?.0 ?? NowPlaying()
                let changedTrack = np.artworkKey != self.nowPlaying.artworkKey
                if np != self.nowPlaying { self.nowPlaying = np }
                if changedTrack { self.loadArtwork(np, url: best?.1) }
            }
        }
    }

    private func query(_ app: String) -> (NowPlaying, String?)? {
        let art = app == "Spotify" ? "artwork url of t" : "\"\""
        let src = """
        tell application "\(app)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & (player state as string) & linefeed & \(art)
        end tell
        """
        guard let out = NSAppleScript(source: src)?.executeAndReturnError(nil).stringValue, !out.isEmpty else {
            return nil
        }
        let parts = out.components(separatedBy: "\n")
        guard parts.count >= 3 else { return nil }
        let np = NowPlaying(app: app, title: parts[0], artist: parts[1], isPlaying: parts[2] == "playing",
                            artworkKey: "\(app)|\(parts[0])|\(parts[1])")
        return (np, parts.count > 3 && !parts[3].isEmpty ? parts[3] : nil)
    }

    private func loadArtwork(_ np: NowPlaying, url: String?) {
        artwork = nil
        guard let app = np.app else { return }
        if let s = url, let u = URL(string: s) {
            URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
                guard let data = data, let img = NSImage(data: data) else { return }
                DispatchQueue.main.async { if self?.nowPlaying.artworkKey == np.artworkKey { self?.artwork = img } }
            }.resume()
        } else if app == "Music" {
            scriptQueue.async { [weak self] in
                let src = "tell application \"Music\" to get raw data of artwork 1 of current track"
                let d = NSAppleScript(source: src)?.executeAndReturnError(nil).data
                let img = d.flatMap { NSImage(data: $0) }
                DispatchQueue.main.async { if self?.nowPlaying.artworkKey == np.artworkKey { self?.artwork = img } }
            }
        }
    }

    func mediaCommand(_ cmd: String) {
        guard let app = nowPlaying.app else { return }
        runScript("tell application \"\(app)\" to \(cmd)") { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refreshMedia() }
        }
        if cmd == "playpause" { nowPlaying.isPlaying.toggle() }
    }

    func openPlayer() {
        let bundle = Self.players.first(where: { $0.name == nowPlaying.app })?.bundle ?? "com.apple.Music"
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func runScript(_ src: String, then: (() -> Void)? = nil) {
        scriptQueue.async {
            _ = NSAppleScript(source: src)?.executeAndReturnError(nil)
            then?()
        }
    }
}

// MARK: - Low-level helpers

/// Bluetooth power via IOBluetooth's preference functions (what the old menu extra used).
enum Bluetooth {
    private typealias Get = @convention(c) () -> Int32
    private typealias Set = @convention(c) (Int32) -> Void
    private static let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)

    static func powerState() -> Bool? {
        guard let h = handle, let sym = dlsym(h, "IOBluetoothPreferenceGetControllerPowerState") else { return nil }
        return unsafeBitCast(sym, to: Get.self)() != 0
    }

    @discardableResult
    static func setPower(_ on: Bool) -> Bool {
        guard let h = handle, let sym = dlsym(h, "IOBluetoothPreferenceSetControllerPowerState") else { return false }
        unsafeBitCast(sym, to: Set.self)(on ? 1 : 0)
        return true
    }
}

/// Built-in display brightness via DisplayServices.
enum Display {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    static func brightness() -> Double? {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(sym, to: Get.self)(CGMainDisplayID(), &v) == 0 ? Double(v) : nil
    }

    static func setBrightness(_ v: Float) {
        guard let h = handle, let sym = dlsym(h, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(sym, to: Set.self)(CGMainDisplayID(), min(1, max(0, v)))
    }
}

/// Output volume via CoreAudio.
enum Audio {
    private static func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return st == noErr ? id : nil
    }

    private static var volumeAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    private static var muteAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    static func volume() -> Float? {
        guard let d = device() else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(d, &volumeAddr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func setVolume(_ v: Float) {
        guard let d = device() else { return }
        var val = Float32(min(1, max(0, v)))
        _ = AudioObjectSetPropertyData(d, &volumeAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
    }

    static func muted() -> Bool? {
        guard let d = device() else { return nil }
        var v = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(d, &muteAddr, 0, nil, &size, &v) == noErr ? v != 0 : nil
    }

    static func setMuted(_ m: Bool) {
        guard let d = device() else { return }
        var val = UInt32(m ? 1 : 0)
        _ = AudioObjectSetPropertyData(d, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
    }
}
