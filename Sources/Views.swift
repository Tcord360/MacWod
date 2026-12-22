import SwiftUI

// Shared look: white text like the system "clear" widget style.
private let primary = Color.white.opacity(0.92)
private let secondary = Color.white.opacity(0.62)

private struct ClearText: ViewModifier {
    @ObservedObject var settings = AppSettings.shared
    func body(content: Content) -> some View {
        // Clear glass doesn't dim what's behind it, so there the text needs a stronger shadow.
        let clear = settings.glassVariant == AppSettings.clearGlass
        let on = settings.textShadow
        content
            .shadow(color: .black.opacity(!on ? 0 : clear ? 0.5 : 0.18), radius: clear ? 1 : 1.2, x: 0, y: 0.5)
            .shadow(color: .black.opacity(on && clear ? 0.4 : 0), radius: 5, x: 0, y: 1)
    }
}

extension View {
    func clearStyle() -> some View { modifier(ClearText()) }
}

// MARK: - Scaling

/// Lays a widget out at "design" size (the shorter side is always 165 pt, like a small
/// widget) and scales it to the real window size, so resizing scales everything evenly
/// while the longer side gets extra room.
struct ScaledWidget<Content: View>: View {
    let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { geo in
            let s = max(0.4, min(geo.size.width, geo.size.height) / 165)
            let design = CGSize(width: geo.size.width / s, height: geo.size.height / s)
            content(design)
                .frame(width: design.width, height: design.height)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

// MARK: - Calendar

struct CalendarWidgetView: View {
    @ObservedObject var clock: ClockModel

    var body: some View {
        let cal = Calendar.current
        let now = clock.now
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now))!
        let days = cal.range(of: .day, in: .month, for: now)!.count
        let firstWeekday = cal.component(.weekday, from: monthStart)
        let offset = (firstWeekday - cal.firstWeekday + 7) % 7
        let today = cal.component(.day, from: now)
        let rows = Int(ceil(Double(offset + days) / 7.0))

        let symbols: [String] = {
            let s = cal.veryShortStandaloneWeekdaySymbols
            let i = cal.firstWeekday - 1
            return Array(s[i...] + s[..<i])
        }()
        let weekendCols: Set<Int> = Set((0..<7).filter { col in
            let wd = (cal.firstWeekday - 1 + col) % 7 + 1   // 1 = Sunday
            return wd == 1 || wd == 7
        })

        let monthName = { () -> String in
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate("MMMM")
            return f.string(from: now).uppercased()
        }()

        VStack(alignment: .leading, spacing: 3) {
            Text(monthName)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(secondary)
                .padding(.leading, 3)
                .padding(.bottom, 1)

            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { col in
                    Text(symbols[col])
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(weekendCols.contains(col) ? secondary : primary)
                        .frame(maxWidth: .infinity)
                }
            }

            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { col in
                            let day = row * 7 + col - offset + 1
                            ZStack {
                                if day == today {
                                    Circle()
                                        .fill(Color.white.opacity(0.32))
                                        .frame(width: 21, height: 21)
                                }
                                if day >= 1 && day <= days {
                                    Text("\(day)")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundColor(day == today ? .white
                                                         : (weekendCols.contains(col) ? secondary : primary))
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        .clearStyle()
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Battery

struct BatteryWidgetView: View {
    @ObservedObject var battery: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.16), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat(battery.percent == nil ? 0 : battery.level))
                    .stroke(primary, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: battery.percent == nil ? "desktopcomputer" : "laptopcomputer")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundColor(primary)
                if battery.charging || battery.pluggedIn {
                    Image(systemName: battery.charging ? "bolt.fill" : "powerplug.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(primary)
                        .padding(3)
                        .offset(y: -33)
                }
            }
            .frame(width: 66, height: 66)

            Spacer(minLength: 0)

            Text(battery.percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 44, weight: .regular))
                .monospacedDigit()
                .foregroundColor(primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .clearStyle()
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Weather

struct WeatherWidgetView: View {
    @ObservedObject var weather: WeatherModel
    var designWidth: CGFloat = 345

    private var hourCount: Int { min(6, max(3, Int((designWidth - 30) / 52))) }
    private var compact: Bool { designWidth < 250 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: -4) {
                    HStack(spacing: 3) {
                        Text(weather.place)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if weather.usingCurrentLocation {
                            Image(systemName: "location.fill")
                                .font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .foregroundColor(primary)
                    Text(weather.temp.map { "\($0)°" } ?? "--°")
                        .font(.system(size: 42, weight: .light))
                        .foregroundColor(primary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Image(systemName: weather.symbol)
                        .font(.system(size: 15))
                        .foregroundColor(primary)
                        .padding(.bottom, 8)
                    if !compact {
                        Text(weather.condition)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(primary)
                    }
                    if let h = weather.high, let l = weather.low {
                        Text("H:\(h)° L:\(l)°")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(primary)
                    }
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                ForEach(Array(weather.hours.prefix(hourCount))) { h in
                    VStack(spacing: 5) {
                        Text(h.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(secondary)
                        Image(systemName: h.symbol)
                            .font(.system(size: 15))
                            .foregroundColor(primary)
                            .frame(height: 18)
                        Text("\(h.temp)°")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(primary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .clearStyle()
        .padding(.horizontal, 15)
        .padding(.top, 12)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Hosting view that reacts to the first click even though widget windows never become key.
final class ClickHostingView<V: View>: NSHostingView<V> {
    /// Right-click menu (Edit Mode / Style / Remove).
    var menuProvider: (() -> NSMenu?)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() ?? super.menu(for: event) }
}
