import AppKit
import ObjectiveC

private typealias SetIntIMP = @convention(c) (AnyObject, Selector, Int) -> Void
private typealias GetBoolIMP = @convention(c) (AnyObject, Selector) -> Bool

#if compiler(>=6.2)
/// Liquid Glass view that refuses macOS's "subdued" (frosted, inactive) state.
/// Desktop widgets live in a background app that is never active, so without this
/// the glass always renders flat and frosted.
@available(macOS 26.0, *)
final class WidgetGlassView: NSGlassEffectView {
    static var keepActive = true

    @objc func set_subduedState(_ value: Int) {
        let sel = NSSelectorFromString("set_subduedState:")
        guard NSGlassEffectView.instancesRespond(to: sel),
              let imp = class_getMethodImplementation(NSGlassEffectView.self, sel) else { return }
        unsafeBitCast(imp, to: SetIntIMP.self)(self, sel, Self.keepActive ? 0 : value)
    }
}
#endif

private var fixedRadiusKey: UInt8 = 0
private var controlCenterKey: UInt8 = 0

enum Glass {
    /// Pin a glass view to its own corner radius (pills, circles) instead of the widget setting.
    static func setFixedRadius(_ view: NSView, _ r: CGFloat?) {
        objc_setAssociatedObject(view, &fixedRadiusKey, r.map { NSNumber(value: Double($0)) }, .OBJC_ASSOCIATION_RETAIN)
    }

    /// Mark a glass view as a Control Center piece (uses the Control Center glass setting).
    static func setControlCenter(_ view: NSView, _ on: Bool) {
        objc_setAssociatedObject(view, &controlCenterKey, NSNumber(value: on), .OBJC_ASSOCIATION_RETAIN)
    }

    private static func chosen(for view: NSView) -> Int {
        let cc = (objc_getAssociatedObject(view, &controlCenterKey) as? NSNumber)?.boolValue ?? false
        return cc ? AppSettings.shared.ccGlassVariant : AppSettings.shared.glassVariant
    }

    // MARK: Clear

    /// On macOS 27 Apple's own "clear" style blurs what's behind it, and private variant 1 is the frosted
    /// regular glass. These variants don't blur or tint. The numbers move between macOS versions,
    /// so `checkClear` looks at what the glass really does and moves on to the next one if it's foggy.
    private static let clearCandidates = [14, 11] + (0...23).filter { $0 != 14 && $0 != 11 }
    private static var clearIndex = 0

    private static var clearVariant: Int {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 { return AppSettings.clearGlass }
        return clearCandidates[min(clearIndex, clearCandidates.count - 1)]
    }

    static func isClear(_ view: NSView) -> Bool { chosen(for: view) == AppSettings.clearGlass }

    /// Call when the views are on screen. True if the clear glass turned out foggy and another variant
    /// was picked: configure the views again, then check again.
    static func checkClear(_ views: [NSView]) -> Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27,
              clearIndex < clearCandidates.count - 1,
              let view = views.first(where: { isClear($0) && $0.window != nil }),
              let layer = view.layer, isFoggy(layer) else { return false }
        clearIndex += 1
        return true
    }

    /// Whether a glass view's background filter blurs or recolors what's behind it.
    static func isFoggy(_ layer: CALayer) -> Bool {
        for case let f as NSObject in layer.filters ?? [] where "\(f)" == "glassBackground" {
            let blur = (f.value(forKey: "inputBlurRadius") as? NSNumber)?.doubleValue ?? 0
            let face = (f.value(forKey: "inputFaceOpacity") as? NSNumber)?.doubleValue ?? 0
            if blur > 0.5 || face > 0.05 { return true }
        }
        return (layer.sublayers ?? []).contains(where: isFoggy)
    }

    private static func radius(for view: NSView) -> CGFloat {
        if let n = objc_getAssociatedObject(view, &fixedRadiusKey) as? NSNumber { return CGFloat(n.doubleValue) }
        return CGFloat(AppSettings.shared.cornerRadius)
    }

    static var isLiquidGlassAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static func make(content: NSView) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let g = WidgetGlassView()
            g.contentView = content
            configure(g)
            return g
        }
        #endif
        // Before macOS 26 there is no Liquid Glass; use the lightest behind-window blur.
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .vibrantDark)
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        content.frame = v.bounds
        content.autoresizingMask = [.width, .height]
        v.addSubview(content)
        configure(v)
        return v
    }

    /// Applies the current settings to a glass view (can be called live).
    static func configure(_ view: NSView) {
        let s = AppSettings.shared
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let g = view as? NSGlassEffectView {
            WidgetGlassView.keepActive = s.keepGlassActive
            g.cornerRadius = radius(for: g)
            let clear = isClear(g)
            let v = clear ? clearVariant : chosen(for: g)
            g.style = v == 0 ? .regular : .clear
            setPrivateInt(g, "_variant", v)
            if s.keepGlassActive { setPrivateInt(g, "_subduedState", 0) }
            // A hairline edge, so a fully see-through widget still reads as a pane of glass.
            g.wantsLayer = true
            g.layer?.cornerRadius = g.cornerRadius
            g.layer?.cornerCurve = .continuous
            g.layer?.borderWidth = clear ? 0.75 : 0
            g.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            if s.tint > 0.001 {
                g.tintColor = NSColor.black.withAlphaComponent(CGFloat(s.tint))
            } else if s.tint < -0.001 {
                g.tintColor = NSColor.white.withAlphaComponent(CGFloat(-s.tint))
            } else {
                g.tintColor = nil
            }
            // The see-through variants ignore tintColor, so Clear draws the tint itself.
            g.layer?.backgroundColor = clear && clearVariant != AppSettings.clearGlass ? g.tintColor?.cgColor : nil
            return
        }
        #endif
        if let v = view as? NSVisualEffectView {
            v.layer?.cornerRadius = radius(for: v)
            v.alphaValue = CGFloat(min(1, 0.8 + max(0, s.tint)))
        }
    }

    /// Sets a private integer property only if this macOS version has it (no crash otherwise).
    static func setPrivateInt(_ obj: NSObject, _ key: String, _ value: Int) {
        let sel = NSSelectorFromString("set\(key):")
        guard obj.responds(to: sel), let imp = obj.method(for: sel) else { return }
        unsafeBitCast(imp, to: SetIntIMP.self)(obj, sel, value)
    }

    /// Calls NSWindow's own implementation of a private BOOL getter, if it exists.
    static func windowSuperBool(_ obj: AnyObject, _ name: String, fallback: Bool) -> Bool {
        let sel = NSSelectorFromString(name)
        guard NSWindow.instancesRespond(to: sel),
              let imp = class_getMethodImplementation(NSWindow.self, sel) else { return fallback }
        return unsafeBitCast(imp, to: GetBoolIMP.self)(obj, sel)
    }
}

/// Borderless desktop-level window that always draws with an "active" appearance.
/// A non-activating panel, so clicking a widget doesn't bring the app's Settings window to the front.
final class WidgetWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc func _hasActiveAppearance() -> Bool {
        AppSettings.shared.keepGlassActive ? true
            : Glass.windowSuperBool(self, "_hasActiveAppearance", fallback: false)
    }

    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool {
        AppSettings.shared.keepGlassActive ? true
            : Glass.windowSuperBool(self, "_hasActiveAppearanceIgnoringKeyFocus", fallback: false)
    }
}
