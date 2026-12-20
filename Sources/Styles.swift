import SwiftUI

private let fg = Color.white.opacity(0.92)
private let fgDim = Color.white.opacity(0.62)

/// Cross-fades between looks when the style changes.
private struct StyleFade: ViewModifier {
    let style: String
    func body(content: Content) -> some View {
        content
            .id(style)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

// MARK: - Calendar

struct CalendarStyled: View {
    @ObservedObject var settings = AppSettings.shared
    let clock: ClockModel

    var body: some View {
        let st = settings.style(.calendar)
        ZStack {
            if st == "date" { BigDateView(clock: clock) } else { CalendarWidgetView(clock: clock) }
        }
        .modifier(StyleFade(style: st))
    }
}

struct BigDateView: View {
    @ObservedObject var clock: ClockModel

    var body: some View {
        let now = clock.now
        let weekday: String = {
            let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEE"); return f.string(from: now)
        }()
        let monthYear: String = {
            let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMMM yyyy"); return f.string(from: now)
        }()
        VStack(alignment: .leading, spacing: 0) {
            Text(weekday.uppercased())
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(fgDim)
            Text("\(Calendar.current.component(.day, from: now))")
                .font(.system(size: 76, weight: .light))
                .foregroundColor(fg)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(monthYear)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(fgDim)
        }
        .clearStyle()
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Weather

struct WeatherStyled: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var weather: WeatherModel
    let designWidth: CGFloat

    var body: some View {
        let st = settings.style(.weather)
        ZStack {
            if st == "simple" {
                SimpleWeatherView(weather: weather)
            } else {
                WeatherWidgetView(weather: weather, designWidth: designWidth)
            }
        }
        .modifier(StyleFade(style: st))
    }
}

struct SimpleWeatherView: View {
    @ObservedObject var weather: WeatherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                Text(weather.place).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if weather.usingCurrentLocation {
                    Image(systemName: "location.fill").font(.system(size: 9, weight: .semibold))
                }
            }
            .foregroundColor(fg)
            Text(weather.temp.map { "\($0)°" } ?? "--°")
                .font(.system(size: 46, weight: .light))
                .foregroundColor(fg)
            Spacer(minLength: 0)
            Image(systemName: weather.symbol).font(.system(size: 16)).foregroundColor(fg)
                .padding(.bottom, 3)
            Text(weather.condition).font(.system(size: 12, weight: .semibold)).foregroundColor(fg).lineLimit(1)
            if let h = weather.high, let l = weather.low {
                Text("H:\(h)° L:\(l)°").font(.system(size: 12, weight: .semibold)).foregroundColor(fg)
            }
        }
        .clearStyle()
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Battery

struct BatterySwitcher: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var battery: BatteryModel
    let size: CGSize

    var body: some View {
        let st = settings.style(.battery)
        let limit: Int = {
            switch st {
            case "mac": return 1
            case "two": return 2
            default: return 4
            }
        }()
        ZStack {
            if limit == 1 || battery.devices.count <= 1 {
                BatteryWidgetView(battery: battery)
            } else {
                MultiBatteryView(battery: battery, size: size, limit: limit)
            }
        }
        .modifier(StyleFade(style: st))
    }
}

// MARK: - Control Center wrappers

struct ConnectivityStyled: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let st = settings.style(.connectivity)
        ZStack {
            if st == "icons" { icons } else { ConnectivityWidgetView(size: size, s: s) }
        }
        .modifier(StyleFade(style: st))
    }

    private var icons: some View {
        let gap: CGFloat = 12
        let wide = size.width >= size.height * 1.6
        let d = wide ? min((size.width - gap * 2) / 3, size.height) : min((size.width - gap) / 2, (size.height - gap) / 2)
        let wifi = CCCircleButton(s: s, size: d, symbol: "wifi", on: c.wifiOn, action: c.toggleWiFi)
        let bt = CCCircleButton(s: s, size: d, symbol: "", on: c.bluetoothOn, bluetooth: true, action: c.toggleBluetooth)
        let air = CCCircleButton(s: s, size: d,
                                 symbol: sfSymbol("airdrop", "dot.radiowaves.up.forward", "antenna.radiowaves.left.and.right"),
                                 on: c.airDropMode != "Receiving Off", action: c.openAirDrop)
        return Group {
            if wide {
                HStack(spacing: gap * s) { wifi; bt; air }
            } else {
                VStack(spacing: gap * s) {
                    HStack(spacing: gap * s) { wifi; bt }
                    air
                }
            }
        }
        .frame(width: size.width * s, height: size.height * s)
    }
}

struct TogglesStyled: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var c = SystemControls.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let st = settings.style(.toggles)
        ZStack {
            if st == "two" {
                let gap: CGFloat = 13
                let wide = size.width >= size.height
                let d = wide ? min((size.width - gap) / 2, size.height) : min(size.width, (size.height - gap) / 2)
                let a = CCCircleButton(s: s, size: d, symbol: "circle.lefthalf.filled", on: c.darkMode, action: c.toggleDarkMode)
                let b = CCCircleButton(s: s, size: d, symbol: sfSymbol("cup.and.heat.waves.fill", "cup.and.saucer.fill", "sun.max.fill"),
                                       on: c.keepAwake, action: c.toggleKeepAwake)
                Group {
                    if wide { HStack(spacing: gap * s) { a; b } } else { VStack(spacing: gap * s) { a; b } }
                }
                .frame(width: size.width * s, height: size.height * s)
            } else {
                TogglesWidgetView(size: size, s: s)
            }
        }
        .modifier(StyleFade(style: st))
    }
}

struct NowPlayingStyled: View {
    @ObservedObject var settings = AppSettings.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let st = settings.style(.nowPlaying)
        NowPlayingWidgetView(size: size, s: s, showArtwork: st != "controls")
            .modifier(StyleFade(style: st))
    }
}

struct SlidersStyled: View {
    @ObservedObject var settings = AppSettings.shared
    let size: CGSize
    let s: CGFloat

    var body: some View {
        let st = settings.style(.sliders)
        SlidersWidgetView(size: size, s: s, showDisplay: st != "sound", showSound: st != "display")
            .modifier(StyleFade(style: st))
    }
}
