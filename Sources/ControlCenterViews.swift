import SwiftUI

private let primary = Color.white.opacity(0.96)
private let secondary = Color.white.opacity(0.68)
let ccBlue = Color(red: 0.0, green: 0.48, blue: 1.0)

// MARK: - Building blocks

/// A real Liquid Glass plate usable as a SwiftUI background. Control Center pieces use
/// the Control Center glass setting; widget previews use the widget glass.
struct GlassPlate: NSViewRepresentable {
    var radius: CGFloat
    var controlCenter = true
    @ObservedObject var settings = AppSettings.shared

    func makeNSView(context: Context) -> NSView {
        let v = Glass.make(content: NSView())
        Glass.setControlCenter(v, controlCenter)
        Glass.setFixedRadius(v, radius)
        Glass.configure(v)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        _ = (settings.glassVariant, settings.ccGlassVariant, settings.tint, settings.keepGlassActive)
        Glass.setControlCenter(v, controlCenter)
        Glass.setFixedRadius(v, radius)
        Glass.configure(v)
    }
}

/// Lays out at real size and hands the content its design size and a scale factor
/// (glass plates can't be scaled with scaleEffect, so these views size by `s` themselves).
struct RealScaled<Content: View>: View {
    var base = NSSize(width: 165, height: 165)
    let content: (CGSize, CGFloat) -> Content

    var body: some View {
        GeometryReader { geo in
            let s = max(0.3, min(geo.size.width / base.width, geo.size.height / base.height))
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

enum CCGlyph {
    case symbol(String)
    case bluetooth
    case airdrop
}

struct CCGlyphView: View {
    let glyph: CCGlyph
    let color: Color
    let size: CGFloat   // size of the circle the glyph sits in

    var body: some View {
        switch glyph {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundColor(color)
        case .bluetooth:
            BluetoothGlyph(color: color).frame(width: size * 0.25, height: size * 0.46)
        case .airdrop:
            AirDropGlyph(color: color).frame(width: size * 0.56, height: size * 0.56)
        }
    }
}

/// The Bluetooth rune (SF Symbols has no Bluetooth logo).
struct BluetoothGlyph: View {
    let color: Color
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Path { p in
                p.move(to: CGPoint(x: w * 0.05, y: h * 0.27))
                p.addLine(to: CGPoint(x: w * 0.9, y: h * 0.71))
                p.addLine(to: CGPoint(x: w * 0.47, y: h))
                p.addLine(to: CGPoint(x: w * 0.47, y: 0))
                p.addLine(to: CGPoint(x: w * 0.9, y: h * 0.29))
                p.addLine(to: CGPoint(x: w * 0.05, y: h * 0.73))
            }
            .stroke(color, style: StrokeStyle(lineWidth: max(1.4, w * 0.19), lineCap: .round, lineJoin: .round))
        }
    }
}

/// AirDrop's concentric rings, open at the bottom, with a dot in the middle.
struct AirDropGlyph: View {
    let color: Color
    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height)
            let lw = max(1.4, w * 0.095)
            ZStack {
                ForEach([1.0, 0.66, 0.33], id: \.self) { f in
                    Circle()
                        .trim(from: 0, to: 0.75)
                        .stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                        .rotationEffect(.degrees(135))
                        .frame(width: w * f - lw, height: w * f - lw)
                }
                Circle().fill(color).frame(width: lw * 1.25, height: lw * 1.25)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Control Center "pill": round badge on the left, title and status on the right.
/// Proportions follow Apple's: badge ≈ 58 % of the height, centred with even padding.
struct CCPill: View {
    let s: CGFloat
    let width: CGFloat
    let height: CGFloat
    let glyph: CCGlyph
    let on: Bool
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        let h = height * s
        let badge = h * 0.58
        let pad = (h - badge) / 2
        Button(action: action) {
            HStack(spacing: h * 0.16) {
                ZStack {
                    Circle().fill(on ? Color.white : Color.white.opacity(0.16))
                    CCGlyphView(glyph: glyph, color: on ? ccBlue : primary, size: badge)
                }
                .frame(width: badge, height: badge)
                VStack(alignment: .leading, spacing: h * 0.01) {
                    Text(title).font(.system(size: h * 0.2, weight: .semibold)).foregroundColor(primary)
                    Text(subtitle).font(.system(size: h * 0.168, weight: .medium)).foregroundColor(secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.leading, pad)
            .padding(.trailing, pad * 0.6)
            .frame(width: width * s, height: h)
            .background(GlassPlate(radius: h / 2))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// Round Control Center button: white when on, glass when off.
struct CCCircleButton: View {
    let s: CGFloat
    let size: CGFloat
    let glyph: CCGlyph
    let on: Bool
    let action: () -> Void

    var body: some View {
        let d = size * s
        Button(action: action) {
            ZStack {
                if on {
                    Circle().fill(Color.white)
                } else {
                    GlassPlate(radius: d / 2)
                }
                CCGlyphView(glyph: glyph, color: on ? Color.black.opacity(0.85) : primary, size: d * 0.86)
            }
            .frame(width: d, height: d)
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
        HStack(spacing: 9 * s) {
            Image(systemName: leading).font(.system(size: 12 * s, weight: .semibold)).foregroundColor(primary)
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
                Image(systemName: trailing).font(.system(size: 14 * s, weight: .semibold)).foregroundColor(primary)
            }
            .buttonStyle(PressStyle())
            .disabled(onTrailingTap == nil)
        }
    }
}

// MARK: - Items

/// Everything needed to draw Wi-Fi / Bluetooth / AirDrop as a pill or a circle.
struct ConnItem {
    let glyph: CCGlyph
    let on: Bool
    let title: String
    let subtitle: String
    let action: () -> Void

    static func make(_ k: WidgetKind, _ c: SystemControls) -> ConnItem {
        switch k {
        case .bluetooth:
            return ConnItem(glyph: .bluetooth, on: c.bluetoothOn, title: "Bluetooth",
                            subtitle: c.bluetoothAvailable ? (c.bluetoothOn ? "On" : "Off") : "Open Settings",
                            action: c.toggleBluetooth)
        case .airdrop:
            return ConnItem(glyph: .airdrop, on: c.airDropMode != "Receiving Off", title: "AirDrop",
                            subtitle: c.airDropMode, action: c.openAirDrop)
        default:
            return ConnItem(glyph: .symbol("wifi"), on: c.wifiOn, title: "Wi-Fi",
                            subtitle: !c.wifiAvailable ? "Unavailable" : (c.wifiOn ? (c.ssid ?? "On") : "Off"),
                            action: c.toggleWiFi)
        }
    }
}

/// Routes every Control Center widget kind to its view.
struct ControlCenterContent: View {
    let id: String
    let kind: WidgetKind
    let size: CGSize
    let s: CGFloat
    @ObservedObject var c = SystemControls.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        switch kind {
        case .connectivity: ConnectivityStyled(id: id, size: size, s: s)
        case .nowPlaying: NowPlayingStyled(id: id, size: size, s: s)
        case .sliders: SlidersStyled(id: id, size: size, s: s)
        case .toggles: TogglesStyled(id: id, size: size, s: s)
        case .wifi, .bluetooth, .airdrop:
            let item = ConnItem.make(kind, c)
            Group {
                if settings.style(id, kind) == "icon" {
                    CCCircleButton(s: s, size: min(size.width, size.height), glyph: item.glyph, on: item.on, action: item.action)
                } else {
                    CCPill(s: s, width: size.width, height: size.height, glyph: item.glyph,
                           on: item.on, title: item.title, subtitle: item.subtitle, action: item.action)
                }
            }
            .frame(width: size.width * s, height: size.height * s)
            .id(settings.style(id, kind))
            .transition(.opacity)
        case .display:
            SliderModule(s: s, width: size.width, height: size.height, kind: .display)
        case .sound:
            SliderModule(s: s, width: size.width, height: size.height, kind: .sound)
        case .darkMode, .keepAwake, .screenshot, .lock:
            CCCircleButton(s: s, size: min(size.width, size.height), glyph: Self.toggleGlyph(kind),
                           on: kind == .darkMode ? c.darkMode : (kind == .keepAwake ? c.keepAwake : false),
                           action: Self.toggleAction(kind, c))
                .frame(width: size.width * s, height: size.height * s)
        default:
            EmptyView()
        }
    }

    static func toggleGlyph(_ k: WidgetKind) -> CCGlyph {
        switch k {
        case .darkMode: return .symbol("circle.lefthalf.filled")
        case .keepAwake: return .symbol(sfSymbol("cup.and.heat.waves.fill", "cup.and.saucer.fill", "sun.max.fill"))
        case .screenshot: return .symbol("camera.viewfinder")
        default: return .symbol("lock.fill")
        }
    }

    static func toggleAction(_ k: WidgetKind, _ c: SystemControls) -> () -> Void {
        switch k {
        case .darkMode: return c.toggleDarkMode
        case .keepAwake: return c.toggleKeepAwake
        case .screenshot: return c.screenshot
        default: return c.lockScreen
        }
    }
}

/// One Display or Sound slider module.
struct SliderModule: View {
    @ObservedObject var c = SystemControls.shared
    let s: CGFloat
    let width: CGFloat
    let height: CGFloat
    let kind: WidgetKind

    var body: some View {
        let h = height * s
        VStack(alignment: .leading, spacing: 5 * s) {
            Text(kind == .display ? "Display" : "Sound")
                .font(.system(size: 13 * s, weight: .semibold)).foregroundColor(primary)
            if kind == .display {
                CCSlider(s: s, value: c.brightness ?? 0, leading: "sun.min.fill", trailing: "sun.max.fill",
                         onChange: { c.setBrightness($0) })
                    .opacity(c.brightness == nil ? 0.4 : 1)
                    .allowsHitTesting(c.brightness != nil)
            } else {
                CCSlider(s: s, value: c.muted ? 0 : c.volume,
                         leading: c.muted ? "speaker.slash.fill" : "speaker.fill",
                         trailing: "speaker.wave.3.fill",
                         onTrailingTap: { c.toggleMute() },
                         onChange: { c.setVolume($0) })
            }
        }
        .padding(.horizontal, 16 * s)
        .frame(width: width * s, height: h, alignment: .leading)
        .background(GlassPlate(radius: min(h / 2, 26 * s)))
    }
}

// MARK: - Groups

struct ConnectivityWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let gap: CGFloat = 15
        let pill = (size.height - gap * 2) / 3
        VStack(spacing: gap * s) {
            ForEach([WidgetKind.wifi, .bluetooth, .airdrop], id: \.self) { k in
                let item = ConnItem.make(k, c)
                CCPill(s: s, width: size.width, height: pill, glyph: item.glyph, on: item.on,
                       title: item.title, subtitle: item.subtitle, action: item.action)
            }
        }
        .frame(width: size.width * s, height: size.height * s, alignment: .top)
    }
}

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
                Button(action: c.openPlayer) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9 * s).fill(Color.white.opacity(0.15))
                        if let art = c.artwork {
                            Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "music.note").font(.system(size: 18 * s)).foregroundColor(secondary)
                        }
                    }
                    .frame(width: 48 * s, height: 48 * s)
                    .clipShape(RoundedRectangle(cornerRadius: 9 * s))
                }
                .buttonStyle(PressStyle())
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
            .padding(.horizontal, 4 * s)
            .padding(.top, showArtwork ? 0 : 6 * s)
            .opacity(playing ? 1 : 0.55)
            if !showArtwork { Spacer(minLength: 0) }
        }
        .padding(15 * s)
        .frame(width: size.width * s, height: size.height * s, alignment: .topLeading)
        .background(GlassPlate(radius: 26 * s))
    }

    private func control(_ symbol: String, size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * s)).foregroundColor(primary)
                .frame(width: 30 * s, height: 30 * s).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct SlidersWidgetView: View {
    let size: CGSize
    let s: CGFloat
    var showDisplay = true
    var showSound = true

    var body: some View {
        let gap: CGFloat = 15
        let both = showDisplay && showSound
        let h = both ? (size.height - gap) / 2 : size.height
        VStack(spacing: gap * s) {
            if showDisplay { SliderModule(s: s, width: size.width, height: h, kind: .display) }
            if showSound { SliderModule(s: s, width: size.width, height: h, kind: .sound) }
        }
        .frame(width: size.width * s, height: size.height * s, alignment: .top)
    }
}

struct TogglesWidgetView: View {
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let gap: CGFloat = 15
        let d = min((size.width - gap) / 2, (size.height - gap) / 2)
        VStack(spacing: gap * s) {
            HStack(spacing: gap * s) {
                button(.darkMode, d)
                button(.keepAwake, d)
            }
            HStack(spacing: gap * s) {
                button(.screenshot, d)
                button(.lock, d)
            }
        }
        .frame(width: size.width * s, height: size.height * s)
    }

    private func button(_ k: WidgetKind, _ d: CGFloat) -> some View {
        CCCircleButton(s: s, size: d, glyph: ControlCenterContent.toggleGlyph(k),
                       on: k == .darkMode ? c.darkMode : (k == .keepAwake ? c.keepAwake : false),
                       action: ControlCenterContent.toggleAction(k, c))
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
