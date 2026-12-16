import AppKit
import SwiftUI

/// Steps for a wheel turned over the view this is the background of, as the web
/// app's ladder scrolls under a wheel: a horizontal ScrollView takes a trackpad's
/// sideways swipe, but a mouse wheel turns up and down, which it lets by. A
/// notch is a step; a trackpad's or a Magic Mouse's points are a step every
/// `pointsPerStep`. Up, the content moving down, is back (-1), as a sideways
/// scroll of the same sign moves the scroll view.
struct WheelSteps: NSViewRepresentable {
    let pointsPerStep: Double
    let step: (Int) -> Void

    func makeNSView(context: Context) -> WheelView { WheelView() }

    func updateNSView(_ view: WheelView, context: Context) {
        view.pointsPerStep = pointsPerStep
        view.step = step
    }
}

/// Watches the window's wheel events rather than taking them, so that clicks
/// and sideways scrolls reach the scroll view in front of it.
final class WheelView: NSView {
    var pointsPerStep = 64.0
    var step: (Int) -> Void = { _ in }
    private var monitor: Any?
    /// Points scrolled toward the next step, by a scroll that reports points.
    private var travel = 0.0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        guard window != nil else {
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.take(event) == true ? nil : event
        }
    }

    /// True where `event` turned the wheel over this view, up or down rather
    /// than sideways, and so is spent.
    private func take(_ event: NSEvent) -> Bool {
        guard event.window === window, !isHiddenOrHasHiddenAncestor, bounds.contains(convert(event.locationInWindow, from: nil)),
            abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        else {
            return false
        }
        let delta = Double(event.scrollingDeltaY)
        guard event.hasPreciseScrollingDeltas else {
            step(delta > 0 ? -1 : 1)
            return true
        }
        if event.phase == .began {
            travel = 0
        }
        travel += delta
        let steps = Int(travel / pointsPerStep)
        if steps != 0 {
            travel -= Double(steps) * pointsPerStep
            step(-steps)
        }
        return true
    }
}
