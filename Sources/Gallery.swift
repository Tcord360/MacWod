import AppKit
import SwiftUI

enum Gallery {
    /// Previews are the real widgets at this scale.
    static let scale: CGFloat = 122.0 / 165.0
    static let innerWidth: CGFloat = GalleryPanel.width - 36
}

/// Callbacks from the gallery to the app.
struct GalleryActions {
    var preview: (WidgetKind) -> AnyView
    var dragChanged: (WidgetKind) -> Void
    var dragEnded: (WidgetKind) -> Void
    var click: (WidgetKind) -> Void
    var done: () -> Void
}

/// Frosted-glass sidebar shown in edit mode. Drag a widget out of it onto the desktop,
/// click one to drop it in the first free spot, or drag a widget back onto it to remove it.
final class GalleryPanel {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static let width: CGFloat = 300
    private let panel: NSPanel
    private(set) var isShown = false

    enum Side { case left, right }
    private(set) var side: Side = .right
    private var movingUntil = Date.distantPast

    init(state: AppState, actions: GalleryActions) {
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 600),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)

        let host = ClickHostingView(rootView: GalleryView(state: state, actions: actions))
        let container = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        let bg = Self.frostedBackground()
        bg.frame = container.bounds
        bg.autoresizingMask = [.width, .height]
        container.addSubview(bg)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
    }

    private static func frostedBackground() -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let g = WidgetGlassView()
            g.style = .regular
            g.cornerRadius = 26
            g.contentView = NSView()
            return g
        }
        #endif
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 26
        v.layer?.masksToBounds = true
        return v
    }

    var frame: NSRect { panel.frame }

    func contains(_ p: NSPoint) -> Bool { isShown && panel.frame.contains(p) }

    private func targetFrame(_ side: Side? = nil) -> NSRect {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = (side ?? self.side) == .right ? vf.maxX - Self.width - 12 : vf.minX + 12
        return NSRect(x: x, y: vf.minY + 12, width: Self.width, height: vf.height - 24)
    }

    /// Where the sidebar will sit (its resting frame, even mid-animation).
    var restingFrame: NSRect { targetFrame() }

    /// Slide to the other side of the screen to get out of the way of a widget being dragged.
    func switchSide() {
        guard isShown, Date() > movingUntil else { return }
        side = side == .right ? .left : .right
        let duration = 0.5
        movingUntil = Date().addingTimeInterval(duration + 0.15)
        animateWindow(panel, to: targetFrame(), duration: duration, easing: .inOut)
    }

    /// Just past the screen edge on its side, where the sidebar rolls in from.
    private func offscreen(_ target: NSRect) -> NSRect {
        target.offsetBy(dx: side == .right ? target.width + 24 : -(target.width + 24), dy: 0)
    }

    func show(level: NSWindow.Level) {
        let target = targetFrame()
        panel.level = level
        if !isShown {
            // Start from wherever it is if it was still rolling out; otherwise from off-screen.
            if !panel.isVisible { panel.setFrame(offscreen(target), display: true) }
            panel.alphaValue = 1
            panel.orderFront(nil)
            animateWindow(panel, to: target, duration: 0.55, easing: .out)
        }
        isShown = true
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        let away = offscreen(targetFrame())
        animateWindow(panel, to: away, duration: 0.32, easing: .in)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak self] in
            guard let self = self, !self.isShown else { return }
            self.panel.orderOut(nil)
        }
    }
}

// MARK: - Sidebar content

private struct GalleryView: View {
    @ObservedObject var s = AppSettings.shared
    @ObservedObject var state: AppState
    let actions: GalleryActions

    private let gap: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Widgets").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                Spacer()
                Button("Done", action: actions.done)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
            }
            Toggle(isOn: $s.freeEdit) {
                Text("Free edit (ignore grid)").foregroundColor(.white.opacity(0.9))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    section("Widgets", WidgetKind.classic)
                    section("Control Center", WidgetKind.controlCenter)
                    section("Control Center Pieces", WidgetKind.modules)
                }
                .padding(.bottom, 8)
            }

            Text("Drag a widget onto your desktop or click to add it (as many as you like). Remove one with its − button or by right-clicking it.")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func previewSize(_ k: WidgetKind) -> CGSize {
        let b = k.baseSize
        let s = min(Gallery.scale, Gallery.innerWidth / b.width)
        return CGSize(width: b.width * s, height: b.height * s)
    }

    /// Packs previews into rows that fit the sidebar.
    private func rows(_ kinds: [WidgetKind]) -> [[WidgetKind]] {
        var out: [[WidgetKind]] = []
        var row: [WidgetKind] = []
        var used: CGFloat = 0
        for k in kinds {
            let w = max(previewSize(k).width, 60)
            if !row.isEmpty && used + gap + w > Gallery.innerWidth + 0.5 {
                out.append(row); row = []; used = 0
            }
            used += (row.isEmpty ? 0 : gap) + w
            row.append(k)
        }
        if !row.isEmpty { out.append(row) }
        return out
    }

    private func section(_ title: String, _ kinds: [WidgetKind]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.white.opacity(0.55))
            ForEach(Array(rows(kinds).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: gap) {
                    ForEach(row, id: \.self) { k in item(k) }
                }
            }
        }
    }

    private func item(_ k: WidgetKind) -> some View {
        let count = s.count(k)
        let size = previewSize(k)
        let w = max(size.width, 60)
        return VStack(spacing: 6) {
            actions.preview(k)
                .frame(width: size.width, height: size.height)
                .frame(width: w)
                .allowsHitTesting(false)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 17, minHeight: 17)
                            .background(Capsule().fill(Color.white))
                            .offset(x: 4, y: -4)
                    }
                }
            Text(k.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .frame(width: w)
        }
        .contentShape(Rectangle())
        .onTapGesture { actions.click(k) }
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { _ in actions.dragChanged(k) }
                .onEnded { _ in actions.dragEnded(k) }
        )
        .help(count > 0 ? "\(count) on your desktop. Drag or click to add another." : "Drag onto the desktop or click to add")
    }
}
