// Temporary: shows the app's own widgets over a striped picture, from an app that isn't in front.
import AppKit
import SwiftUI
final class Stripes: NSView {
    override func draw(_ r: NSRect) {
        NSGradient(colors: [NSColor(white: 0.1, alpha: 1), NSColor(white: 0.95, alpha: 1)])!.draw(in: bounds, angle: 0)
        var x: CGFloat = -400, i = 0
        while x < bounds.width {
            [NSColor.white, .systemOrange, .systemBlue, .systemGreen, .black][i % 5].setStroke()
            let p = NSBezierPath(); p.lineWidth = 7; p.move(to: NSPoint(x: x, y: 0)); p.line(to: NSPoint(x: x + 400, y: bounds.height)); p.stroke()
            x += 60; i += 1
        }
    }
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let scr = NSScreen.screens[0].frame
AppDefaults.store.set(4, forKey: "glassVariant")   // what an untouched install has saved
let s = AppSettings.shared
print("migrated to", s.glassVariant); s.saveMigration()
let back = NSWindow(contentRect: scr, styleMask: .borderless, backing: .buffered, defer: false)
back.contentView = Stripes(); back.level = .floating; back.orderFrontRegardless()
var keep: [NSWindow] = [], glasses: [NSView] = []
let clock = ClockModel(), battery = BatteryModel(); clock.start(); battery.start()
func put(_ v: AnyView, _ x: CGFloat, _ y: CGFloat) {
    let w = WidgetWindow(contentRect: NSRect(x: x, y: y, width: 165, height: 165), styleMask: .borderless, backing: .buffered, defer: false)
    w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
    w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1); w.appearance = NSAppearance(named: .darkAqua)
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 165, height: 165))
    let g = Glass.make(content: NSHostingView(rootView: v)); g.frame = box.bounds; g.autoresizingMask = [.width, .height]
    box.addSubview(g); w.contentView = box; w.orderFrontRegardless(); keep.append(w); glasses.append(g)
}
for i in 0..<5 { let x = 20 + CGFloat(i) * 195
    put(AnyView(ScaledWidget { _ in CalendarWidgetView(clock: clock) }), x, 420)
    put(AnyView(ScaledWidget { _ in BatteryWidgetView(battery: battery) }), x, 230) }
let out = CommandLine.arguments[1]
func shot(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "\(out)/\(n).png"]; try? p.run(); p.waitUntilExit() }
func pass(_ names: [String]) {
    guard let n = names.first else { exit(0) }
    s.glassVariant = n == "before" ? 4 : AppSettings.clearGlass
    s.tint = n == "tinted" ? 0.2 : 0
    glasses.forEach(Glass.configure)
    func check(_ left: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if left > 0, Glass.checkClear(glasses) { print(n, "was foggy, next"); glasses.forEach(Glass.configure); check(left - 1); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                print(n, "foggy:", glasses[0].layer.map(Glass.isFoggy) ?? true, "variant:", glasses[0].value(forKey: "_variant") ?? "?")
                shot(n); pass(Array(names.dropFirst()))
            }
        }
    }
    check(25)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pass(["before", "after", "tinted"]) }
app.run()
