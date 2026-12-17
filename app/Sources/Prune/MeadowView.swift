import AppKit
import SwiftUI

/// Hosts the pixel meadow. Pixels are always a whole number of points wide, so they stay sharp.
struct MeadowView: NSViewRepresentable {
    var growth: Double
    var bloom: Double
    var hover: Bool

    func makeNSView(context: Context) -> MeadowNSView { MeadowNSView() }

    func updateNSView(_ view: MeadowNSView, context: Context) {
        view.target = MeadowState(growth: growth, hover: hover ? 1 : 0, bloom: bloom)
    }
}

final class MeadowNSView: NSView {
    private static let pixel: CGFloat = 3
    private static let frameTime = 1.0 / 12 // slow enough to feel hand-drawn, cheap enough to forget

    var target = MeadowState() {
        didSet { if shown == nil || target != oldValue { targetChanged() } }
    }

    private var shown: MeadowState?
    private let picture = CALayer()
    private var timer: Timer?
    private var watchers: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        picture.magnificationFilter = .nearest
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer?.addSublayer(picture)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Rehearsal.reducesMotion }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watchers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }
        watchers = []
        guard let window else { return updateTimer() }
        watchers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTimer() }
            },
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTimer() }
            },
        ]
        updateTimer()
        draw()
    }

    /// Animate only while someone can see it, and only if they like motion.
    private func updateTimer() {
        let isVisible = window?.occlusionState.contains(.visible) == true || Rehearsal.isOn
        let wanted = isVisible && !isStill
        if wanted, timer == nil {
            let timer = Timer(timeInterval: Self.frameTime, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = Self.frameTime / 4
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !wanted {
            timer?.invalidate()
            timer = nil
        }
    }

    private func targetChanged() {
        guard shown != nil else {
            var first = target
            first.bloom = min(target.bloom, 5) // let the rest pop up
            shown = first
            return draw()
        }
        if isStill {
            shown = target
            draw()
        }
    }

    private func tick() {
        guard var s = shown else { return }
        s.time += Self.frameTime
        s.growth += (target.growth - s.growth) * 0.12
        s.hover += (target.hover - s.hover) * 0.35
        // Flowers open one after another, hurrying when many are due.
        let gap = target.bloom - s.bloom
        s.bloom = abs(gap) < 0.02 ? target.bloom : s.bloom + (gap > 0 ? min(gap, max(0.22, gap * 0.10)) : max(gap, min(-0.5, gap * 0.3)))
        shown = s
        draw()
    }

    override func layout() {
        super.layout()
        draw()
    }

    private func draw() {
        let columns = Int((bounds.width / Self.pixel).rounded(.up)), lines = Int((bounds.height / Self.pixel).rounded(.up))
        guard let shown, let image = MeadowRenderer.image(width: columns, height: lines, state: shown) else { return }
        let size = CGSize(width: CGFloat(columns) * Self.pixel, height: CGFloat(lines) * Self.pixel)
        picture.frame = CGRect(x: 0, y: bounds.height - size.height, width: size.width, height: size.height)
        picture.contents = image
    }
}
