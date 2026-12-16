import Foundation

/// Walking the sky view's observer with the keys, as the web app's `SkyMovement`
/// (ADR 0003): W, A, S and D across the ground along the aim's azimuth, E and Q
/// the eye up and down, Shift faster. The camera moves every frame, but where it
/// came to rest is reported only once the keys have been still for
/// `settleDelay`: a station move predicts every active satellite's passes again
/// and makes a new link, once a walk rather than every frame.
public struct SkyWalk: Sendable {
    /// A key of the walk, by its place on the keyboard rather than the letter it
    /// types, as the web's `code`: WASD keeps its shape on AZERTY and QWERTZ.
    public enum Key: Sendable, Hashable {
        /// W, S, A and D.
        case forward, back, left, right
        /// E and Q.
        case up, down
    }

    /// Metres a second.
    public static let walkSpeed = 20.0
    /// At 8x, about a minute a kilometre: the range over which the sky visibly changes.
    public static let sprintFactor = 8.0
    /// Seconds: a frame this long is a window coming back, not a step.
    static let maximumStep = 0.1
    /// Seconds: rides out the gap between two taps of a key.
    public static let settleDelay = 0.35

    private var held: Set<Key> = []
    private var sprint = false
    /// The uptime of the last step, in seconds.
    private var lastStep: Double?
    /// When a walk not yet reported becomes reportable; pushed on by every step a
    /// key is held.
    private var settleAt: Double?

    public init() {}

    /// A key down, `key` nil for one that is not the walk's, with Shift held for
    /// a sprint. With Control, Option or Command it is a `shortcut`, which stops the
    /// walk rather than joins it: its key's release may go to what it opens.
    public mutating func press(_ key: Key?, sprint: Bool, shortcut: Bool = false) {
        self.sprint = sprint
        if shortcut {
            return releaseAll()
        }
        if let key {
            held.insert(key)
        }
    }

    /// A key up. Taken wherever it comes from: a key that never comes back up
    /// walks forever.
    public mutating func release(_ key: Key?, sprint: Bool) {
        self.sprint = sprint
        if let key {
            held.remove(key)
        }
    }

    /// Every key let go, as when the keyboard goes elsewhere. The walk so far is
    /// still reported: letting go ends a walk, it does not cancel it.
    public mutating func releaseAll() {
        held.removeAll()
        sprint = false
    }

    /// Moves `camera` by the keys held since the last step, at `now` in seconds,
    /// once the view has landed (`settled`): during a flight the camera is where
    /// it is going, not where the view is. True once the keys have been still for
    /// `settleDelay` after a walk, when where the camera stands is to be reported.
    mutating func step(at now: Double, camera: inout SkyCamera, settled: Bool) -> Bool {
        let elapsed = lastStep.map { min(now - $0, Self.maximumStep) } ?? 0
        lastStep = now
        guard settled else {
            return false
        }
        if !held.isEmpty {
            walk(&camera, seconds: elapsed)
            settleAt = now + Self.settleDelay
            return false
        }
        guard let settleAt, now >= settleAt else {
            return false
        }
        self.settleAt = nil
        return true
    }

    private func walk(_ camera: inout SkyCamera, seconds: Double) {
        guard seconds > 0 else {
            return
        }
        let offset = Self.offset(held: held, azimuth: camera.azimuth, seconds: seconds, sprint: sprint)
        if offset.x != 0 || offset.y != 0 {
            camera.walk(east: offset.x, north: offset.y)
        }
        if offset.z != 0 {
            camera.eyeHeight += offset.z
        }
    }

    /// East, north and up in metres for `seconds` of the keys `held`, facing
    /// `azimuth` (radians clockwise from north). Forward follows the azimuth, never
    /// the pitch: the view mostly looks up, and the height keys climb.
    static func offset(held: Set<Key>, azimuth: Double, seconds: Double, sprint: Bool) -> SIMD3<Double> {
        var forward = 0.0
        var right = 0.0
        var up = 0.0
        for key in held {
            switch key {
            case .forward: forward += 1
            case .back: forward -= 1
            case .right: right += 1
            case .left: right -= 1
            case .up: up += 1
            case .down: up -= 1
            }
        }
        let distance = walkSpeed * (sprint ? sprintFactor : 1) * seconds
        // A diagonal is no faster. Across the ground only: climbing is a movement of its own.
        let diagonal = hypot(forward, right)
        if diagonal > 0 {
            forward /= diagonal
            right /= diagonal
        }
        return SIMD3(
            (forward * sin(azimuth) + right * cos(azimuth)) * distance,
            (forward * cos(azimuth) - right * sin(azimuth)) * distance,
            up * distance)
    }
}
