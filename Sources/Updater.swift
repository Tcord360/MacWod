import AppKit

/// Checks the GitHub "latest" release of Tcord360/MacWod and installs it in place.
final class Updater: ObservableObject {
    static let shared = Updater()

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(build: Int)
        case downloading
        case installing
        case failed(String)
    }

    @Published var status: Status = .idle
    @Published var autoCheck: Bool { didSet { UserDefaults.standard.set(autoCheck, forKey: "autoCheckUpdates") } }

    private let releaseAPI = URL(string: "https://api.github.com/repos/Tcord360/MacWod/releases/tags/latest")!
    private var downloadURL: URL?
    private var timer: Timer?

    var currentBuild: Int { Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    var currentVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        return "\(v) (build \(currentBuild))"
    }
    var isBusy: Bool { [.checking, .downloading, .installing].contains(status) }

    private init() {
        autoCheck = UserDefaults.standard.object(forKey: "autoCheckUpdates") as? Bool ?? true
    }

    /// Call once at launch: checks shortly after start and then every 12 hours.
    func startAutomaticChecks() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.automaticCheck() }
        let t = Timer(timeInterval: 12 * 3600, repeats: true) { [weak self] _ in self?.automaticCheck() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func automaticCheck() {
        guard autoCheck, !isBusy else { return }
        check { [weak self] in
            guard let self = self, case .available(let build) = self.status else { return }
            // Ask once per new build.
            guard UserDefaults.standard.integer(forKey: "skippedBuild") != build else { return }
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "A new version of MacWod is available"
            a.informativeText = "Build \(build) is ready (you have build \(self.currentBuild)). Update now? MacWod will restart."
            a.addButton(withTitle: "Update Now")
            a.addButton(withTitle: "Later")
            if a.runModal() == .alertFirstButtonReturn {
                self.install()
            } else {
                UserDefaults.standard.set(build, forKey: "skippedBuild")
            }
        }
    }

    func check(then: (() -> Void)? = nil) {
        status = .checking
        var req = URLRequest(url: releaseAPI, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacWod/\(currentBuild)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            guard let self = self else { return }
            let result: Status
            var url: URL?
            if let error = error {
                result = .failed(error.localizedDescription)
            } else if (resp as? HTTPURLResponse)?.statusCode != 200 {
                result = .failed("GitHub answered \((resp as? HTTPURLResponse)?.statusCode ?? 0).")
            } else if let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let name = json["name"] as? String ?? ""
                let assets = json["assets"] as? [[String: Any]] ?? []
                url = assets.first(where: { ($0["name"] as? String) == "MacWod.zip" })?["browser_download_url"]
                    .flatMap { $0 as? String }.flatMap(URL.init(string:))
                if let build = Self.buildNumber(in: name), url != nil {
                    result = build > self.currentBuild ? .available(build: build) : .upToDate
                } else {
                    result = .failed("Couldn't read the latest release.")
                }
            } else {
                result = .failed("Couldn't read the latest release.")
            }
            DispatchQueue.main.async {
                self.downloadURL = url
                self.status = result
                then?()
            }
        }.resume()
    }

    private static func buildNumber(in title: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: "build (\\d+)", options: .caseInsensitive),
              let m = re.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
              let r = Range(m.range(at: 1), in: title) else { return nil }
        return Int(title[r])
    }

    func install() {
        guard let url = downloadURL else { check(); return }
        let appPath = Bundle.main.bundlePath
        if appPath.contains("/AppTranslocation/") || appPath.hasPrefix("/Volumes/") {
            status = .failed("Move MacWod.app to your Applications folder first, open it from there, then update.")
            return
        }
        let parent = (appPath as NSString).deletingLastPathComponent
        guard FileManager.default.isWritableFile(atPath: parent) else {
            status = .failed("No permission to replace MacWod in \(parent).")
            return
        }

        status = .downloading
        URLSession.shared.downloadTask(with: url) { [weak self] tmp, resp, error in
            guard let self = self else { return }
            func fail(_ msg: String) { DispatchQueue.main.async { self.status = .failed(msg) } }
            guard let tmp = tmp, error == nil, (resp as? HTTPURLResponse)?.statusCode == 200 else {
                return fail(error?.localizedDescription ?? "Download failed.")
            }
            DispatchQueue.main.async { self.status = .installing }

            let fm = FileManager.default
            let work = fm.temporaryDirectory.appendingPathComponent("MacWodUpdate-\(UUID().uuidString)")
            let zip = work.appendingPathComponent("MacWod.zip")
            let out = work.appendingPathComponent("extracted")
            do {
                try fm.createDirectory(at: out, withIntermediateDirectories: true)
                try fm.moveItem(at: tmp, to: zip)
            } catch { return fail(error.localizedDescription) }

            guard Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path]) == 0 else {
                return fail("Couldn't unzip the update.")
            }
            let newApp = out.appendingPathComponent("MacWod.app")
            guard let b = Bundle(url: newApp), b.bundleIdentifier == Bundle.main.bundleIdentifier else {
                return fail("The downloaded file isn't MacWod.")
            }
            guard Self.run("/usr/bin/codesign", ["--verify", newApp.path]) == 0 else {
                return fail("The downloaded app failed its signature check.")
            }
            _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

            // Swap the bundles after we quit, then relaunch. Restores the old app if anything fails.
            let script = """
            pid="$1"; old="$2"; new="$3"
            while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
            rm -rf "$old.new" "$old.bak"
            if /usr/bin/ditto "$new" "$old.new" && mv "$old" "$old.bak" && mv "$old.new" "$old"; then
              rm -rf "$old.bak"
            else
              [ -d "$old.bak" ] && [ ! -d "$old" ] && mv "$old.bak" "$old"
              rm -rf "$old.new"
            fi
            rm -rf "\(work.path)"
            /usr/bin/open "$old"
            """
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), appPath, newApp.path]
            do { try p.run() } catch { return fail(error.localizedDescription) }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }.resume()
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
