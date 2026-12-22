// Temporary: compares glass settings over a striped picture, from an app that isn't in front.
import AppKit
import ObjectiveC

func dump(_ c: AnyClass, _ pat: String) {
    var n: UInt32 = 0
    guard let l = class_copyMethodList(c, &n) else { return }
    let names = (0..<Int(n)).map { NSStringFromSelector(method_getName(l[$0])) }
        .filter { $0.range(of: pat, options: [.regularExpression, .caseInsensitive]) != nil }.sorted()
    print("== \(c)", names.joined(separator: " "))
}
dump(NSGlassEffectView.self, ".")
dump(NSWindow.self, "appearance|glass|forceMain")
if let c = NSClassFromString("NSGlassEffectContainerView") { dump(c, ".") }

func call(_ o: NSObject, _ s: String, _ v: Bool) -> Bool {
    let sel = NSSelectorFromString(s)
    guard o.responds(to: sel), let imp = o.method(for: sel) else { return false }
    typealias F = @convention(c) (AnyObject, Selector, Bool) -> Void
    unsafeBitCast(imp, to: F.self)(o, sel, v); return true
}

final class Stripes: NSView {
    override func draw(_ r: NSRect) {
        NSColor(white: 0.12, alpha: 1).setFill(); bounds.fill()
        var x: CGFloat = 0, i = 0
        while x < bounds.width {
            [NSColor.white, .systemOrange, .systemBlue, .systemGreen][i % 4].setFill()
            NSRect(x: x, y: 0, width: 6, height: bounds.height).fill(); x += 24; i += 1
        }
    }
}

struct Cfg { var name: String; var variant: Int; var fix: String; var dark = true; var scrim: Int? = nil }
var cfgs: [Cfg] = []
for fix in ["plain", "now", "force", "now+force"] {
    for v in [4, 1, 0, 8, 2, 11] { cfgs.append(Cfg(name: "\(fix) v\(v)", variant: v, fix: fix)) }
}
for v in [4, 1, 8] { cfgs.append(Cfg(name: "now+force LIGHT v\(v)", variant: v, fix: "now+force", dark: false)) }
for v in [4, 1, 8] { cfgs.append(Cfg(name: "now+force scrim0 v\(v)", variant: v, fix: "now+force", scrim: 0)) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let scr = NSScreen.screens[0].frame
let cols = 6, W: CGFloat = 150, H: CGFloat = 110, gap: CGFloat = 14
let rowsN = (cfgs.count + cols - 1) / cols
let area = NSRect(x: 20, y: scr.height - 40 - CGFloat(rowsN) * (H + gap) - gap, width: CGFloat(cols) * (W + gap) + gap, height: CGFloat(rowsN) * (H + gap) + gap)
let back = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
back.contentView = Stripes(); back.level = .floating; back.orderFrontRegardless()
var keep: [NSWindow] = [], rects: [NSRect] = []
let lvl = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
for (i, c) in cfgs.enumerated() {
    let f = NSRect(x: area.minX + gap + CGFloat(i % cols) * (W + gap),
                   y: area.maxY - gap - H - CGFloat(i / cols) * (H + gap), width: W, height: H)
    let now = c.fix.contains("now")
    let w: NSWindow = now ? WidgetWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
                          : NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
    w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.level = lvl
    w.appearance = NSAppearance(named: c.dark ? .darkAqua : .aqua)
    let t = NSTextField(labelWithString: c.name); t.textColor = .white; t.font = .systemFont(ofSize: 10)
    let g: NSGlassEffectView = now ? WidgetGlassView() : NSGlassEffectView()
    g.contentView = t; g.cornerRadius = 24
    g.style = c.variant == 0 ? .regular : .clear
    Glass.setPrivateInt(g, "_variant", c.variant)
    if now { Glass.setPrivateInt(g, "_subduedState", 0) }
    if let s = c.scrim { Glass.setPrivateInt(g, "_scrimState", s) }
    w.contentView = g
    if c.fix.contains("force") { let ok = call(w, "_setForceMainAppearance:", true); if i % cols == 0 { print("force main responds:", ok) } }
    w.orderFrontRegardless(); keep.append(w); rects.append(f)
}
/// Contrast between neighbouring columns: high = stripes show through sharply.
func measure(_ path: String) {
    guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("NO SCREENSHOT"); return }
    let rep = NSBitmapImageRep(cgImage: cg); let k = CGFloat(cg.width) / scr.width
    func m(_ r: NSRect) -> (Double, Double) {
        let y = Int((scr.height - r.midY + 25) * k); var v: [Double] = []
        for x in Int((r.minX + 30) * k)..<Int((r.maxX - 30) * k) {
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            v.append(0.299 * Double(c.redComponent) + 0.587 * Double(c.greenComponent) + 0.114 * Double(c.blueComponent))
        }
        let a = v.reduce(0, +) / Double(v.count)
        return (a, (v.map { ($0 - a) * ($0 - a) }.reduce(0, +) / Double(v.count)).squareRoot())
    }
    for (i, c) in cfgs.enumerated() { let r = m(rects[i]); print(c.name.padding(toLength: 28, withPad: " ", startingAt: 0), String(format: "mean %.3f contrast %.3f", r.0, r.1)) }
}
let out = CommandLine.arguments[1]
func tree(_ l: CALayer, _ d: Int) {
    var line = String(repeating: " ", count: d) + "\(type(of: l)) op=\(l.opacity) hidden=\(l.isHidden) \(Int(l.bounds.width))x\(Int(l.bounds.height))"
    if let b = l.backgroundColor { line += " bg=\(b.components ?? [])" }
    for f in (l.filters ?? []) + (l.backgroundFilters ?? []) + [l.compositingFilter].compactMap({ $0 }) {
        line += "\n" + String(repeating: " ", count: d + 2) + "filter \(f)"
        if let o = f as? NSObject, o.responds(to: NSSelectorFromString("inputKeys")), let ks = o.value(forKey: "inputKeys") as? [String] {
            for k in ks { if let v = o.value(forKey: k) { line += " \(k)=\("\(v)".prefix(90).replacingOccurrences(of: "\n", with: " "))" } }
        }
    }
    print(line); for s in l.sublayers ?? [] { tree(s, d + 1) }
}
print("tint amount:", UserDefaults.standard.object(forKey: "NSGlassTintAmount") ?? "nil")
DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
    print("active:", app.isActive)
    if CommandLine.arguments.contains("tree") { for i in [0, 1, 2, 18] { print("--- tree", cfgs[i].name); if let l = keep[i].contentView?.layer { tree(l, 0) } else { print("no layer") } } }
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", out]
    try? p.run(); p.waitUntilExit(); measure(out); exit(0)
}
app.run()
