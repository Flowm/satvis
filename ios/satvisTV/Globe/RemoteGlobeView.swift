import MetalKit
import SatvisRender
import SwiftUI
import os

private let log = Logger(subsystem: "org.frcy.app.satvis", category: "globe")

/// What the remote does while the globe has it.
struct GlobeRemote {
    /// What the ring and the arrows do.
    let ring: RemoteRing
    /// Select clicked.
    let click: () -> Void
    /// Select held.
    let hold: () -> Void
    /// Left (-1) or right (1) clicked where the ring steps the clock, and again while held.
    let skip: (Int) -> Void
    let playPause: () -> Void
    let back: () -> Void
}

/// What the remote's ring does on the globe, which a hold of Select switches. A swipe
/// turns the globe under either; the ring turning it is for a remote without a touch
/// surface, or one set to clicks alone.
enum RemoteRing: String {
    /// Up and down zoom, left and right step the clock.
    case zoom
    /// Each side turns the globe.
    case turn
}

/// The Metal globe on a TV. It takes the remote while `hasRemote`, and is then all that
/// can have the focus. Laid out in a smaller stage than the screen's points
/// (`GlobeStage`), it draws `pixelsPerPoint` pixels to each of its own.
struct RemoteGlobeView: UIViewRepresentable {
    let hasRemote: Bool
    let remote: GlobeRemote
    let pixelsPerPoint: Double
    /// The screen's own pixels to one of its points, which its labels are set at.
    let screenScale: Double
    let frameRate: Int
    let onRenderer: (GlobeRenderer) -> Void

    func makeUIView(context: Context) -> RemoteMTKView {
        let view = RemoteMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.pixelsPerPoint = pixelsPerPoint
        view.preferredFramesPerSecond = frameRate
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "Globe"
        view.accessibilityLabel = String(localized: "Globe")
        Task {
            do {
                let renderer = try await GlobeRenderer.make(view: view, naturalEarth: Bundle.main.url(forResource: "NaturalEarthII", withExtension: nil), screenScale: screenScale)
                view.renderer = renderer
                onRenderer(renderer)
            } catch {
                log.error("No globe: \(error, privacy: .public)")
            }
        }
        return view
    }

    func updateUIView(_ view: RemoteMTKView, context: Context) {
        view.remote = remote
        view.pixelsPerPoint = pixelsPerPoint
        view.hasRemote = hasRemote
        if view.preferredFramesPerSecond != frameRate {
            view.preferredFramesPerSecond = frameRate
        }
    }
}

/// The view the renderer draws into, and the remote's touches and presses on it: UIKit's,
/// as SwiftUI has no drag on tvOS.
final class RemoteMTKView: MTKView {
    var remote: GlobeRemote?
    weak var renderer: GlobeRenderer?
    /// Drawable pixels to a point of this view.
    var pixelsPerPoint = 1.0 {
        didSet {
            if pixelsPerPoint != oldValue {
                sizeDrawable()
            }
        }
    }
    /// Whether the globe takes the remote.
    var hasRemote = false {
        didSet {
            if hasRemote != oldValue {
                if !hasRemote {
                    letGo()
                }
                setNeedsFocusUpdate()
            }
        }
    }

    private var motion = RemoteMotion()
    /// Runs while `motion` moves the camera.
    private var link: CADisplayLink?
    private var lastStep: CFTimeInterval?
    private var lastTranslation = CGPoint.zero
    /// Waits out Select's hold, and repeats a held step of the clock.
    private var selecting: Task<Void, Never>?
    private var skipping: Task<Void, Never>?
    /// Whether Select's hold has done what it does, and its lift is no click.
    private var wasHeld = false

    /// The iPhone's hold (`GlobeView.holdDuration`).
    private static let holdDuration = Duration.milliseconds(500)
    /// Between a held step of the clock and the next.
    private static let skipInterval = Duration.milliseconds(300)
    /// Points of the stage to one of the touch surface's: a swipe across the surface
    /// reports about the screen's 1,920, which turned the globe right round.
    private static let swipeGain = 0.35

    override init(frame: CGRect, device: (any MTLDevice)?) {
        super.init(frame: frame, device: device)
        autoResizeDrawable = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped))
        pan.allowedTouchTypes = [UITouch.TouchType.indirect.rawValue as NSNumber]
        addGestureRecognizer(pan)
    }

    @available(*, unavailable) required init(coder: NSCoder) {
        fatalError("Not from a storyboard")
    }

    override var canBecomeFocused: Bool { hasRemote }

    override func layoutSubviews() {
        super.layoutSubviews()
        sizeDrawable()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            letGo()
        }
    }

    private func sizeDrawable() {
        let size = CGSize(width: (bounds.width * pixelsPerPoint).rounded(), height: (bounds.height * pixelsPerPoint).rounded())
        if size.width > 0, size.height > 0, size != drawableSize {
            drawableSize = size
        }
    }

    // MARK: The touch surface

    /// Stops a swipe running on: the pan begins only once the finger has moved.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touches.contains(where: { $0.type == .indirect }) {
            motion.touch()
        }
        super.touchesBegan(touches, with: event)
    }

    @objc private func swiped(_ pan: UIPanGestureRecognizer) {
        guard hasRemote else {
            return
        }
        // In the window's points, which the stage's scale leaves alone.
        let translation = pan.translation(in: nil)
        switch pan.state {
        case .began:
            motion.touch()
            lastTranslation = .zero
            fallthrough
        case .changed:
            let delta = SIMD2(Double(translation.x - lastTranslation.x), Double(translation.y - lastTranslation.y)) * Self.swipeGain
            lastTranslation = translation
            renderer?.drag(by: delta, viewSize: bounds.size)
        case .ended:
            let velocity = pan.velocity(in: nil)
            motion.release(velocity: SIMD2(Double(velocity.x), Double(velocity.y)) * Self.swipeGain)
            run()
        default: break
        }
    }

    // MARK: The buttons

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !began($0.type) }
        if !rest.isEmpty {
            super.pressesBegan(rest, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !ended($0.type, cancelled: false) }
        if !rest.isEmpty {
            super.pressesEnded(rest, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.filter { !ended($0.type, cancelled: true) }
        if !rest.isEmpty {
            super.pressesCancelled(rest, with: event)
        }
    }

    /// Whether the globe takes a button gone down.
    private func began(_ press: UIPress.PressType) -> Bool {
        guard hasRemote, let remote else {
            return false
        }
        switch press {
        case .select:
            wasHeld = false
            selecting?.cancel()
            selecting = Task { [weak self] in
                try? await Task.sleep(for: Self.holdDuration)
                guard let self, !Task.isCancelled else {
                    return
                }
                wasHeld = true
                self.remote?.hold()
            }
        case .upArrow, .downArrow, .leftArrow, .rightArrow: push(press, ring: remote.ring)
        // As they lift, or the lift would go to what has the focus by then.
        case .playPause, .menu: break
        default: return false
        }
        return true
    }

    /// Whether the globe took the button that has come up.
    private func ended(_ press: UIPress.PressType, cancelled: Bool) -> Bool {
        switch press {
        case .select:
            selecting?.cancel()
            if hasRemote, !wasHeld, !cancelled {
                remote?.click()
            }
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            skipping?.cancel()
            motion.lift()
        case .playPause where hasRemote:
            if !cancelled {
                remote?.playPause()
            }
        case .menu where hasRemote:
            if !cancelled {
                remote?.back()
            }
        default: return false
        }
        return true
    }

    private func push(_ press: UIPress.PressType, ring: RemoteRing) {
        switch (ring, press) {
        case (.zoom, .upArrow): motion.zoom(nearer: true)
        case (.zoom, .downArrow): motion.zoom(nearer: false)
        case (.zoom, _):
            let direction = press == .leftArrow ? -1 : 1
            remote?.skip(direction)
            skipping?.cancel()
            skipping = Task { [weak self] in
                while true {
                    try? await Task.sleep(for: Self.skipInterval)
                    guard let self, !Task.isCancelled else {
                        return
                    }
                    self.remote?.skip(direction)
                }
            }
            return
        case (.turn, .upArrow): motion.turn(.up)
        case (.turn, .downArrow): motion.turn(.down)
        case (.turn, .leftArrow): motion.turn(.left)
        case (.turn, _): motion.turn(.right)
        }
        run()
    }

    /// Stops what the remote was doing, as the menu takes it.
    private func letGo() {
        selecting?.cancel()
        skipping?.cancel()
        motion.stop()
        link?.invalidate()
        link = nil
    }

    // MARK: Motion between the events

    /// Moves the camera every frame until `motion` is still.
    private func run() {
        guard link == nil, !motion.isStill else {
            return
        }
        lastStep = nil
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        // A stall is no leap across the globe.
        let seconds = min(link.timestamp - (lastStep ?? link.timestamp - link.duration), 0.1)
        lastStep = link.timestamp
        let step = motion.step(seconds: seconds)
        if step.drag != .zero {
            renderer?.drag(by: step.drag, viewSize: bounds.size)
        }
        if step.zoom != 1 {
            renderer?.zoom(by: step.zoom)
        }
        if motion.isStill {
            link.invalidate()
            self.link = nil
        }
    }
}
