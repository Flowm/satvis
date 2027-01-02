import Testing
import simd

@testable import SatvisRender

/// The Apple TV remote's swipes and clicks between their events.
struct RemoteMotionTests {
    private static let frame = 1.0 / 60

    /// Steps until still, at most ten seconds, summing the drag and the zoom.
    private func run(_ motion: inout RemoteMotion) -> (drag: SIMD2<Double>, zoom: Double, seconds: Double) {
        var (drag, zoom, seconds) = (SIMD2<Double>(), 1.0, 0.0)
        while !motion.isStill, seconds < 10 {
            let step = motion.step(seconds: Self.frame)
            drag += step.drag
            zoom *= step.zoom
            seconds += Self.frame
        }
        return (drag, zoom, seconds)
    }

    @Test func startsStill() {
        var motion = RemoteMotion()
        #expect(motion.isStill)
        #expect(motion.step(seconds: Self.frame) == RemoteMotion.Step())
    }

    @Test func aSwipeRunsOnAndStops() {
        var motion = RemoteMotion()
        motion.release(velocity: SIMD2(1000, -500))
        let end = run(&motion)
        #expect(end.drag.x > 100 && end.drag.x < 400)
        #expect(abs(end.drag.y + end.drag.x / 2) < 1)
        #expect(end.zoom == 1)
        #expect(end.seconds < 2)
    }

    @Test func aFingerStopsASwipe() {
        var motion = RemoteMotion()
        motion.release(velocity: SIMD2(1000, 0))
        _ = motion.step(seconds: Self.frame)
        motion.touch()
        #expect(motion.isStill)
    }

    @Test func aSwipeHasATopSpeedAndNoNonsense() {
        var fast = RemoteMotion()
        fast.release(velocity: SIMD2(1e6, 0))
        #expect(fast.step(seconds: Self.frame).drag.x <= RemoteMotion.fastestFlick * Self.frame + 1e-9)
        var broken = RemoteMotion()
        broken.release(velocity: SIMD2(.nan, 0))
        #expect(broken.isStill)
    }

    @Test(arguments: RemoteMotion.Direction.allCases) func aClickTurnsALittle(direction: RemoteMotion.Direction) {
        var motion = RemoteMotion()
        motion.turn(direction)
        motion.lift()
        let end = run(&motion)
        #expect(length(end.drag) > 20 && length(end.drag) < 120)
        // As a Mac's arrows: left drags the globe right, up drags it down.
        switch direction {
        case .up: #expect(end.drag.y > 0 && end.drag.x == 0)
        case .down: #expect(end.drag.y < 0 && end.drag.x == 0)
        case .left: #expect(end.drag.x > 0 && end.drag.y == 0)
        case .right: #expect(end.drag.x < 0 && end.drag.y == 0)
        }
    }

    @Test func aHeldArrowKeepsGoing() {
        var motion = RemoteMotion()
        motion.zoom(nearer: true)
        var zoom = 1.0
        for _ in 0..<60 {
            zoom *= motion.step(seconds: Self.frame).zoom
        }
        #expect(!motion.isStill)
        #expect(zoom > 2.4 && zoom < 3)
        motion.lift()
        #expect(run(&motion).zoom < 1.15)
    }

    @Test func outUndoesInClickForClick() {
        var motion = RemoteMotion()
        motion.zoom(nearer: true)
        motion.lift()
        let nearer = run(&motion).zoom
        motion.zoom(nearer: false)
        motion.lift()
        #expect(nearer > 1.15)
        #expect(abs(nearer * run(&motion).zoom - 1) < 0.02)
    }

    @Test func stopsForTheMenu() {
        var motion = RemoteMotion()
        motion.turn(.left)
        _ = motion.step(seconds: Self.frame)
        motion.stop()
        #expect(motion.isStill)
    }
}
