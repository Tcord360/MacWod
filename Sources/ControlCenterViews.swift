import SwiftUI

private let primary = Color.white.opacity(0.95)
private let secondary = Color.white.opacity(0.7)

// MARK: - Building blocks

/// A real Liquid Glass plate (same glass as the widgets) usable as a SwiftUI background.
struct GlassPlate: NSViewRepresentable {
    var radius: CGFloat
    @ObservedObject var settings = AppSettings.shared

    func makeNSView(context: Context) -> NSView {
        let v = Glass.make(content: NSView())
        Glass.setFixedRadius(v, radius)
        Glass.configure(v)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        _ = (settings.glassVariant, settings.tint, settings.keepGlassActive)
        Glass.setFixedRadius(v, radius)
        Glass.configure(v)
    }
}

/// Lays out at real size and hands the content a scale factor (glass plates can't be
/// scaled with scaleEffect, so these widgets size everything by `s` themselves).
struct RealScaled<Content: View>: View {
    let content: (CGSize, CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            let s = max(0.4, min(geo.size.width, geo.size.height) / 165)
            content(CGSize(width: geo.size.width / s, height: geo.size.height / s), s)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// Springy press feedback like Control Center.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// First SF Symbol name that exists on this macOS version.
func sfSymbol(_ names: String...) -> String {
    names.first(where: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }) ?? "circle"
}

private let ccBlue = Color(red: 0.0, green: 0.48, blue: 1.0)

/// Round icon badge: white with a blue glyph when on, frosted white glyph when off.
struct IconBadge: View {
    let symbol: String
    let on: Bool
    let size: CGFloat
    var bluetooth = false

    var body: some View {
        ZStack {
            Circle().fill(on ? Color.white : Color.white.opacity(0.18))
            if bluetooth {
                BluetoothGlyph(color: on ? ccBlue : primary)
                    .frame(width: size * 0.3, height: size * 0.5)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundColor(on ? ccBlue : primary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct CCPill: View {
    let s: CGFloat
    let height: CGFloat
    let symbol: String
    let on: Bool
    let title: String
    let subtitle: String
    var bluetooth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9 * s) {
                IconBadge(symbol: symbol, on: on, size: (height - 12) * s, bluetooth: bluetooth)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 13 * s, weight: .semibold)).foregroundColor(primary)
                    Text(subtitle).font(.system(size: 11 * s, weight: .medium)).foregroundColor(secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6 * s)
            .frame(height: height * s)
            .frame(maxWidth: .infinity)
            .background(GlassPlate(radius: height * s / 2))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

struct CCCircleButton: View {
    let s: CGFloat
    let size: CGFloat
    let symbol: String
    let on: Bool
    var bluetooth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if on {
                    Circle().fill(Color.white)
                } else {
                    GlassPlate(radius: size * s / 2)
                }
                if bluetooth {
                    BluetoothGlyph(color: on ? ccBlue : primary)
                        .frame(width: size * s * 0.22, height: size * s * 0.38)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: size * s * 0.36, weight: .semibold))
                        .foregroundColor(on ? Color.black.opacity(0.85) : primary)
                }
            }
            .frame(width: size * s, height: size * s)
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Thin Control-Center-style slider. Changes apply continuously while dragging.
struct CCSlider: View {
    let s: CGFloat
    let value: Double
    let leading: String
    let trailing: String
    var onTrailingTap: (() -> Void)? = nil
    let onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 8 * s) {
            Image(systemName: leading).font(.system(size: 11 * s, weight: .semibold)).foregroundColor(primary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.22)).frame(height: 5 * s)
                    Capsule().fill(primary).frame(width: max(5 * s, geo.size.width * value), height: 5 * s)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    onChange(min(1, max(0, g.location.x / max(1, geo.size.width))))
                })
            }
            .frame(height: 22 * s)
            Button(action: { onTrailingTap?() }) {
                Image(systemName: trailing).font(.system(size: 13 * s, weight: .semibold)).foregroundColor(primary)
            }
            .buttonStyle(PressStyle())
            .disabled(onTrailingTap == nil)
        }
    }
}

// MARK: - Connectivity (Wi-Fi, Bluetooth, AirDrop)

struct ConnectivityWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let gap: CGFloat = 8
        let pill = max(36, (size.height - gap * 2) / 3)
        VStack(spacing: gap * s) {
            CCPill(s: s, height: pill, symbol: "wifi", on: c.wifiOn, title: "Wi-Fi",
                   subtitle: !c.wifiAvailable ? "Unavailable" : (c.wifiOn ? (c.ssid ?? "On") : "Off"),
                   action: c.toggleWiFi)
            CCPill(s: s, height: pill, symbol: "", on: c.bluetoothOn, title: "Bluetooth",
                   subtitle: c.bluetoothAvailable ? (c.bluetoothOn ? "On" : "Off") : "Open Settings",
                   bluetooth: true, action: c.toggleBluetooth)
            CCPill(s: s, height: pill, symbol: sfSymbol("airdrop", "dot.radiowaves.up.forward", "antenna.radiowaves.left.and.right"),
                   on: c.airDropMode != "Receiving Off",
                   title: "AirDrop", subtitle: c.airDropMode, action: c.openAirDrop)
        }
        .frame(width: size.width * s, height: size.height * s, alignment: .top)
    }
}

/// The Bluetooth rune, drawn as a path (SF Symbols has no Bluetooth logo).
struct BluetoothGlyph: View {
    let color: Color
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Path { p in
                p.move(to: CGPoint(x: w * 0.1, y: h * 0.28))
                p.addLine(to: CGPoint(x: w * 0.85, y: h * 0.72))
                p.addLine(to: CGPoint(x: w * 0.5, y: h))
                p.addLine(to: CGPoint(x: w * 0.5, y: 0))
                p.addLine(to: CGPoint(x: w * 0.85, y: h * 0.28))
                p.addLine(to: CGPoint(x: w * 0.1, y: h * 0.72))
            }
            .stroke(color, style: StrokeStyle(lineWidth: max(1.5, w * 0.2), lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Now Playing

struct NowPlayingWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat
    var showArtwork = true

    var body: some View {
        let np = c.nowPlaying
        let playing = np.title != nil
        VStack(alignment: .leading, spacing: 6 * s) {
            if showArtwork {
            HStack(alignment: .top) {
                Button(action: c.openPlayer) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8 * s).fill(Color.white.opacity(0.15))
                        if let art = c.artwork {
                            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "music.note").font(.system(size: 18 * s)).foregroundColor(secondary)
                        }
                    }
                    .frame(width: 46 * s, height: 46 * s)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * s))
                }
                .buttonStyle(PressStyle())
                Spacer()
            }
            }
            Spacer(minLength: 0)
            Text(playing ? (np.title ?? "") : "Not Playing")
                .font(.system(size: 14 * s, weight: .semibold)).foregroundColor(primary).lineLimit(1)
            if playing {
                Text(np.artist ?? "").font(.system(size: 12 * s, weight: .medium))
                    .foregroundColor(secondary).lineLimit(1)
            }
            HStack {
                control("backward.fill", size: 15) { c.mediaCommand("previous track") }
                Spacer()
                control(np.isPlaying ? "pause.fill" : "play.fill", size: showArtwork ? 22 : 28) { c.mediaCommand("playpause") }
                Spacer()
                control("forward.fill", size: 15) { c.mediaCommand("next track") }
            }
            .padding(.horizontal, 6 * s)
            .padding(.top, showArtwork ? 0 : 8 * s)
            .opacity(playing ? 1 : 0.55)
            if !showArtwork { Spacer(minLength: 0) }
        }
        .padding(14 * s)
        .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
        .background(GlassPlate(radius: CGFloat(AppSettings.shared.cornerRadius) * s))
    }

    private func control(_ symbol: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * s)).foregroundColor(primary)
                .frame(width: 30 * s, height: 30 * s).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Display & Sound

struct SlidersWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat
    var showDisplay = true
    var showSound = true

    var body: some View {
        let gap: CGFloat = 15
        let both = showDisplay && showSound
        let h = both ? (size.height - gap) / 2 : size.height
        VStack(spacing: gap * s) {
            if showDisplay {
            module("Display", h: h) {
                CCSlider(s: s, value: c.brightness ?? 0, leading: "sun.min.fill", trailing: "sun.max.fill",
                         onChange: { c.setBrightness($0) })
                    .opacity(c.brightness == nil ? 0.4 : 1)
                    .allowsHitTesting(c.brightness != nil)
            }
            }
            if showSound {
            module("Sound", h: h) {
                CCSlider(s: s, value: c.muted ? 0 : c.volume,
                         leading: c.muted ? "speaker.slash.fill" : "speaker.fill",
                         trailing: "speaker.wave.3.fill",
                         onTrailingTap: { c.toggleMute() },
                         onChange: { c.setVolume($0) })
            }
            }
        }
        .frame(width: size.width * s, height: size.height * s, alignment: .top)
    }

    private func module<C: View>(_ title: String, h: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4 * s) {
            Text(title).font(.system(size: 13 * s, weight: .semibold)).foregroundColor(primary)
            content()
        }
        .padding(.horizontal, 14 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: h * s)
        .background(GlassPlate(radius: min(h * s / 2, 24 * s)))
    }
}

// MARK: - Quick toggles

struct TogglesWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let gap: CGFloat = 13
        let d = min((size.width - gap) / 2, (size.height - gap) / 2)
        VStack(spacing: gap * s) {
            HStack(spacing: gap * s) {
                CCCircleButton(s: s, size: d, symbol: "circle.lefthalf.filled", on: c.darkMode, action: c.toggleDarkMode)
                CCCircleButton(s: s, size: d, symbol: sfSymbol("cup.and.heat.waves.fill", "cup.and.saucer.fill", "sun.max.fill"), on: c.keepAwake, action: c.toggleKeepAwake)
            }
            HStack(spacing: gap * s) {
                CCCircleButton(s: s, size: d, symbol: "camera.viewfinder", on: false, action: c.screenshot)
                CCCircleButton(s: s, size: d, symbol: "lock.fill", on: false, action: c.lockScreen)
            }
        }
        .frame(width: size.width * s, height: size.height * s)
    }
}

// MARK: - Battery (Mac + Bluetooth devices)

struct BatteryRing: View {
    let device: BatteryDevice
    let lineWidth: CGFloat
    let iconSize: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(device.percent) / 100)
                .stroke(primary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: device.symbol)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundColor(primary)
            if device.charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: iconSize * 0.4, weight: .bold))
                    .foregroundColor(primary)
                    .offset(y: -iconSize * 1.32)
            }
        }
    }
}

struct MultiBatteryView: View {
    @ObservedObject var battery: BatteryModel
    let size: CGSize   // design size
    var limit = 4

    var body: some View {
        let devices = Array(battery.devices.prefix(limit))
        Group {
            if size.width >= 300 || devices.count <= 2 {
                // Wide: rings in a row with percentages, like Apple's medium battery widget.
                HStack(spacing: 0) {
                    ForEach(devices) { d in
                        VStack(spacing: 10) {
                            BatteryRing(device: d, lineWidth: 6, iconSize: 22).frame(width: 62, height: 62)
                            Text("\(d.percent)%").font(.system(size: 16, weight: .semibold))
                                .monospacedDigit().foregroundColor(primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                // Small: 2×2 grid of rings.
                let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(devices) { d in
                        BatteryRing(device: d, lineWidth: 5, iconSize: 18)
                            .frame(width: 58, height: 58)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(width: size.width, height: size.height)
    }
}
