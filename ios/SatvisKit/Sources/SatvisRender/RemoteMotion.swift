import Foundation

/// How an Apple TV remote moves the camera between its events: a swipe runs on and
/// slows, and a click on the ring turns or zooms for as long as it is held, both
/// eased, since a click has no travel of its own to follow. Stepped once a frame.
public struct RemoteMotion: Sendable, Equatable {
    /// A side of the remote's ring, or of any remote's arrows.
    public enum Direction: Sendable, CaseIterable {
        case up, down, left, right
    }

    /// What to move the camera by.
    public struct Step: Sendable, Equatable {
        /// As `GlobeRenderer.drag(by:viewSize:)` takes it, in points.
        public var drag = SIMD2<Double>()
        /// As `GlobeRenderer.zoom(by:)` takes it: nearer above 1.
        public var zoom = 1.0
    }

    /// Points a second a held arrow turns the globe at, on a stage 1,097 points wide:
    /// across it in about two seconds.
    static let turnRate = 520.0
    /// The zoom a second of a held arrow makes, in its logarithm: from the whole globe to a
    /// city in six seconds.
    static let zoomRate = log(3.0)
    /// Seconds a click counts as held at least, so the shortest still moves something.
    static let shortestHold = 0.14
    /// Seconds a held arrow takes to most of its speed, and to stop from it.
    static let easing = 0.09
    /// The web app's flick: the velocity decays by 0.94 every 16.7 ms, and ends under 20 points a second.
    static let flickDecay = 0.94
    static let flickEnd = 20.0
    static let fastestFlick = 4000.0

    /// Points a second a swipe still runs on at.
    private var flick = SIMD2<Double>()
    /// Points a second an arrow turns at now, and the zoom's logarithm a second.
    private var turning = SIMD2<Double>()
    private var zooming = 0.0
    /// What they ease towards.
    private var turnTarget = SIMD2<Double>()
    private var zoomTarget = 0.0
    /// Seconds since the arrow went down, and whether it is still down.
    private var held = 0.0
    private var isDown = false

    public init() {}

    /// Whether nothing moves, and stepping can stop.
    public var isStill: Bool { flick == .zero && turning == .zero && zooming == 0 && turnTarget == .zero && zoomTarget == 0 }

    /// A finger has landed on the touch surface, which stops a swipe running on.
    public mutating func touch() {
        flick = .zero
    }

    /// A swipe has lifted at `velocity`, in points a second.
    public mutating func release(velocity: SIMD2<Double>) {
        let speed = (velocity * velocity).sum().squareRoot()
        guard speed.isFinite, speed > Self.flickEnd else {
            flick = .zero
            return
        }
        flick = velocity * min(1, Self.fastestFlick / speed)
    }

    /// An arrow has gone down: the globe turns under the view towards that side, as
    /// a Mac's arrow keys turn it.
    public mutating func turn(_ direction: Direction) {
        press()
        zoomTarget = 0
        turnTarget =
            switch direction {
            case .up: SIMD2(0, Self.turnRate)
            case .down: SIMD2(0, -Self.turnRate)
            case .left: SIMD2(Self.turnRate, 0)
            case .right: SIMD2(-Self.turnRate, 0)
            }
    }

    /// An arrow that zooms has gone down.
    public mutating func zoom(nearer: Bool) {
        press()
        turnTarget = .zero
        zoomTarget = nearer ? Self.zoomRate : -Self.zoomRate
    }

    /// The arrow is up again.
    public mutating func lift() {
        isDown = false
        if held >= Self.shortestHold {
            rest()
        }
    }

    /// Stops at once, as when the menu takes the remote.
    public mutating func stop() {
        self = RemoteMotion()
    }

    /// `seconds` on: what to move the camera by.
    public mutating func step(seconds: Double) -> Step {
        guard seconds > 0 else {
            return Step()
        }
        let ease = 1 - exp(-seconds / Self.easing)
        turning += (turnTarget - turning) * ease
        zooming += (zoomTarget - zooming) * ease
        let step = Step(drag: (turning + flick) * seconds, zoom: exp(zooming * seconds))
        flick *= pow(Self.flickDecay, seconds / 0.0167)
        if (flick * flick).sum().squareRoot() < Self.flickEnd {
            flick = .zero
        }
        held += seconds
        if !isDown, held >= Self.shortestHold {
            rest()
        }
        if turnTarget == .zero, (turning * turning).sum().squareRoot() < 1 {
            turning = .zero
        }
        if zoomTarget == 0, abs(zooming) < 0.005 {
            zooming = 0
        }
        return step
    }

    private mutating func press() {
        flick = .zero
        held = 0
        isDown = true
    }

    private mutating func rest() {
        turnTarget = .zero
        zoomTarget = 0
    }
}
