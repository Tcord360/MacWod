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
var cfgs: [Cfg] = [Cfg(name: "style clear only", variant: -1, fix: "now"), Cfg(name: "style regular only", variant: -2, fix: "now"),
    Cfg(name: "clear, plain window", variant: -1, fix: "plain"), Cfg(name: "clear LIGHT", variant: -1, fix: "now", dark: false)]
for v in 0...23 { cfgs.append(Cfg(name: "v\(v)", variant: v, fix: "now")) }
for v in [4, 1, -1] { cfgs.append(Cfg(name: "noblur v\(v)", variant: v, fix: "now+tweak")) }
for v in [11] { cfgs.append(Cfg(name: "plain v\(v)", variant: v, fix: "plain")) }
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
    let hold = NSView(frame: NSRect(origin: .zero, size: f.size)); t.frame = NSRect(x: 14, y: 8, width: 130, height: 14); hold.addSubview(t)
    let g: NSGlassEffectView = now ? WidgetGlassView() : NSGlassEffectView()
    g.frame = hold.bounds; g.contentView = hold; g.cornerRadius = 24
    g.style = (c.variant == 0 || c.variant == -2) ? .regular : .clear
    if c.variant >= 0 { Glass.setPrivateInt(g, "_variant", c.variant) } else { print(c.name, "variant is", g.value(forKey: "_variant") ?? "?") }
    if now { Glass.setPrivateInt(g, "_subduedState", 0) }
    if let s = c.scrim { Glass.setPrivateInt(g, "_scrimState", s) }
    let box = NSView(frame: NSRect(origin: .zero, size: f.size))
    g.frame = box.bounds; g.autoresizingMask = [.width, .height]; box.addSubview(g); w.contentView = box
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
    for (i, c) in cfgs.enumerated() { let r = m(rects[i]); print(c.name.padding(toLength: 28, withPad: " ", startingAt: 0), String(format: "mean %.3f contrast %.3f", r.0, r.1), info(keep[i])) }
}
let out = CommandLine.arguments[1]
func glassFilter(_ l: CALayer) -> NSObject? {
    for f in l.filters ?? [] { if let o = f as? NSObject, "\(o)" == "glassBackground" { return o } }
    for s in l.sublayers ?? [] { if let f = glassFilter(s) { return f } }
    return nil
}
func findLayer(_ l: CALayer) -> CALayer? {
    if (l.filters ?? []).contains(where: { "\($0)" == "glassBackground" }) { return l }
    for s in l.sublayers ?? [] { if let f = findLayer(s) { return f } }
    return nil
}
func info(_ w: NSWindow) -> String {
    guard let l = w.contentView?.layer, let f = glassFilter(l) else { return "no filter" }
    return ["BlurRadius", "BlurOpacity0", "BlurOpacity1", "BlurOpacity2", "BlurOpacity3", "FaceOpacity", "FaceColorMatrixWhite", "FaceColorMatrixBlack", "FaceColorMatrixMaxLuma", "FaceColorMatrixSaturation"]
        .map { "\($0.replacingOccurrences(of: "FaceColorMatrix", with: "f").replacingOccurrences(of: "BlurOpacity", with: "b"))=\(f.value(forKey: "input" + $0) ?? "-")" }.joined(separator: " ")
}
DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
    for (i, c) in cfgs.enumerated() where c.fix.contains("tweak") {
        guard let l = keep[i].contentView?.layer, let b = findLayer(l) else { print("no layer"); continue }
        b.setValue(0, forKeyPath: "filters.glassBackground.inputBlurRadius")
        b.setValue(0, forKeyPath: "filters.glassBackground.inputFaceOpacity")
    }
}
print("tint amount:", UserDefaults.standard.object(forKey: "NSGlassTintAmount") ?? "nil")
DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
    print("active:", app.isActive)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", out]
    try? p.run(); p.waitUntilExit(); measure(out); exit(0)
}
app.run()
