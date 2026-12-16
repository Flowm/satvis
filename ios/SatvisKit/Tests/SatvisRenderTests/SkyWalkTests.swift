import Foundation
import SatvisCore
import Testing
import simd

@testable import SatvisRender

/// The walk, driven through `press`, `release` and `step` as the frame loop
/// drives it: the web app's `SkyMovement.test.ts`, case for case.
@Suite struct SkyWalkTests {
    private static let degree = Double.pi / 180

    /// In Munich, facing `azimuth` degrees and `pitch` up.
    private static func munich(azimuth: Double = 0, pitch: Double = 30) -> SkyCamera {
        SkyCamera(latitude: 48.1372, longitude: 11.5756, azimuth: azimuth * degree, pitch: pitch * degree)
    }

    /// Munich moved `east` and `north` metres.
    private static func munich(east: Double, north: Double) -> SkyCamera {
        var moved = munich()
        moved.walk(east: east, north: north)
        return moved
    }

    /// On the ellipsoid.
    private static func metres(_ from: SkyCamera, _ to: SkyCamera) -> Double {
        simd.distance(fixedPosition(latitude: from.latitude, longitude: from.longitude), fixedPosition(latitude: to.latitude, longitude: to.longitude))
    }

    /// Holds `keys` for `seconds` across `frames` steps: a step longer than a frame is capped.
    private static func walk(_ keys: [SkyWalk.Key], from start: SkyCamera = munich(), sprint: Bool = false, seconds: Double = 1, frames: Int = 20) -> SkyCamera {
        var walk = SkyWalk()
        var camera = start
        var now = 1.0
        _ = walk.step(at: now, camera: &camera, settled: true)
        for key in keys {
            walk.press(key, sprint: sprint)
        }
        for _ in 0..<frames {
            now += seconds / Double(frames)
            _ = walk.step(at: now, camera: &camera, settled: true)
        }
        return camera
    }

    // MARK: Walking

    @Test func forwardGoesTheWayTheViewIsFacingAtTheWalkingSpeed() {
        let walked = Self.walk([.forward])
        #expect(abs(Self.metres(Self.munich(), walked) - SkyWalk.walkSpeed) < 0.05)
        // Facing north, so due north.
        #expect(Self.metres(Self.munich(east: 0, north: SkyWalk.walkSpeed), walked) < 0.01)
    }

    @Test func backGoesTheOtherWayAndRightStrafesToTheRightOfTheAim() {
        #expect(Self.metres(Self.munich(east: 0, north: -SkyWalk.walkSpeed), Self.walk([.back])) < 0.01)
        #expect(Self.metres(Self.munich(east: SkyWalk.walkSpeed, north: 0), Self.walk([.right])) < 0.01)
    }

    @Test func forwardFollowsTheAimRatherThanTheCompass() {
        // Facing east: forward is east, and left of the aim is north.
        let east = Self.munich(azimuth: 90)
        #expect(Self.metres(Self.munich(east: SkyWalk.walkSpeed, north: 0), Self.walk([.forward], from: east)) < 0.01)
        #expect(Self.metres(Self.munich(east: 0, north: SkyWalk.walkSpeed), Self.walk([.left], from: east)) < 0.01)
    }

    @Test func lookingUpDoesNotWalkIntoTheSky() {
        // Forward at 80° pitch would otherwise be a takeoff.
        let steep = Self.walk([.forward], from: Self.munich(pitch: 80))
        #expect(abs(Self.metres(Self.munich(), steep) - SkyWalk.walkSpeed) < 0.05)
        #expect(steep.eyeHeight == 2)
    }

    @Test func aDiagonalIsNoShortcutToGoingFaster() {
        #expect(abs(Self.metres(Self.munich(), Self.walk([.forward, .right])) - SkyWalk.walkSpeed) < 0.05)
    }

    @Test func oppositeKeysCancel() {
        #expect(Self.metres(Self.munich(), Self.walk([.forward, .back])) < 0.01)
    }

    @Test func upLiftsTheEyeAndDownSetsItBackWithoutMovingAcrossTheGround() {
        let up = Self.walk([.up])
        #expect(abs(up.eyeHeight - (2 + SkyWalk.walkSpeed)) < 1e-6)
        #expect(Self.metres(Self.munich(), up) < 0.01)

        var high = Self.munich()
        high.eyeHeight = 100
        #expect(abs(Self.walk([.down], from: high).eyeHeight - (100 - SkyWalk.walkSpeed)) < 1e-6)
    }

    @Test func theEyeStaysBetweenAPersonsHeightAndFiveKilometres() {
        #expect(Self.walk([.down]).eyeHeight == SkyCamera.eyeHeightRange.lowerBound)
        #expect(Self.walk([.up], sprint: true, seconds: 40, frames: 2400).eyeHeight == SkyCamera.eyeHeightRange.upperBound)
    }

    @Test func shiftCoversGround() {
        let sprinted = Self.walk([.forward], sprint: true)
        #expect(abs(Self.metres(Self.munich(), sprinted) - SkyWalk.walkSpeed * SkyWalk.sprintFactor) < 0.5)
    }

    @Test func theDistanceIsTheSameHoweverTheSecondIsCutIntoFrames() {
        #expect(abs(Self.metres(Self.munich(), Self.walk([.forward], frames: 10)) - SkyWalk.walkSpeed) < 0.05)
        #expect(abs(Self.metres(Self.munich(), Self.walk([.forward], frames: 120)) - SkyWalk.walkSpeed) < 0.05)
    }

    @Test func aWindowComingBackDoesNotTeleport() {
        // Ten seconds between frames is a window that was not drawn, not ten seconds of walking.
        var walk = SkyWalk()
        var camera = Self.munich()
        _ = walk.step(at: 0, camera: &camera, settled: true)
        walk.press(.forward, sprint: false)
        _ = walk.step(at: 10, camera: &camera, settled: true)
        #expect(Self.metres(Self.munich(), camera) <= SkyWalk.walkSpeed * SkyWalk.maximumStep + 1e-6)
    }

    @Test func nothingMovesUntilTheCameraHasLanded() {
        var walk = SkyWalk()
        var camera = Self.munich()
        _ = walk.step(at: 0, camera: &camera, settled: false)
        walk.press(.forward, sprint: false)
        _ = walk.step(at: 1, camera: &camera, settled: false)
        #expect(camera == Self.munich())
    }

    // MARK: Which keys count

    @Test func aShortcutStopsTheWalkRatherThanJoiningIt() {
        // The release of a key already down may go to whatever the shortcut opens.
        var walk = SkyWalk()
        var camera = Self.munich()
        _ = walk.step(at: 0, camera: &camera, settled: true)
        walk.press(.forward, sprint: false)
        walk.press(nil, sprint: false, shortcut: true)
        _ = walk.step(at: 0.05, camera: &camera, settled: true)
        #expect(camera == Self.munich())
    }

    @Test func theKeyboardGoingElsewhereLetsGoOfEveryKey() {
        // A key held as the window loses the keyboard never sends its release here.
        var walk = SkyWalk()
        var camera = Self.munich()
        _ = walk.step(at: 0, camera: &camera, settled: true)
        walk.press(.forward, sprint: true)
        walk.press(.up, sprint: true)
        walk.releaseAll()
        _ = walk.step(at: 0.05, camera: &camera, settled: true)
        #expect(camera == Self.munich())
    }

    @Test func shiftAloneChangesThePaceOfAKeyHeld() {
        var walk = SkyWalk()
        var camera = Self.munich()
        _ = walk.step(at: 0, camera: &camera, settled: true)
        walk.press(.forward, sprint: false)
        walk.press(nil, sprint: true)
        _ = walk.step(at: 0.05, camera: &camera, settled: true)
        #expect(abs(Self.metres(Self.munich(), camera) - SkyWalk.walkSpeed * SkyWalk.sprintFactor * 0.05) < 0.01)
    }

    // MARK: Settling

    @Test func theWalkIsReportedOnceTheKeysHaveBeenStill() {
        var walk = SkyWalk()
        var camera = Self.munich()
        #expect(!walk.step(at: 0, camera: &camera, settled: true))
        walk.press(.forward, sprint: false)
        // Still walking: a station move every frame would predict every pass again.
        #expect(!walk.step(at: 0.5, camera: &camera, settled: true))

        walk.release(.forward, sprint: false)
        #expect(!walk.step(at: 0.6, camera: &camera, settled: true))
        #expect(walk.step(at: 0.6 + SkyWalk.settleDelay, camera: &camera, settled: true))
        #expect(!walk.step(at: 5, camera: &camera, settled: true))
    }

    @Test func aPauseShorterThanTheSettleDoesNotSplitOneWalkIntoTwo() {
        var walk = SkyWalk()
        var camera = Self.munich()
        var reports = 0
        let script: [(Double, SkyWalk.Key?, Bool)] = [
            (0, nil, false), (0.1, .forward, true), (0.2, .forward, false), (0.3, .forward, true), (0.4, .forward, false),
            (0.4 + SkyWalk.settleDelay, nil, false), (5, nil, false),
        ]
        for (now, key, down) in script {
            if let key, down {
                walk.press(key, sprint: false)
            } else if let key {
                walk.release(key, sprint: false)
            }
            reports += walk.step(at: now, camera: &camera, settled: true) ? 1 : 0
        }
        #expect(reports == 1)
    }

    @Test func nothingIsReportedWhenNothingWalked() {
        var walk = SkyWalk()
        var camera = Self.munich()
        let reported = stride(from: 0.0, to: 5, by: 0.1).contains { walk.step(at: $0, camera: &camera, settled: true) }
        #expect(!reported)
    }

    // MARK: In the camera rig

    /// On the home view with a frame drawn.
    private static func rig() -> CameraRig {
        var rig = CameraRig()
        rig.resize(aspectRatio: 390.0 / 844)
        _ = rig.pose(uptime: 0, time: 0, model: { _ in .noModel }, target: { _, _ in nil }, groundHeight: { _ in 0 })
        return rig
    }

    /// What each step of `rig` at these uptimes reports.
    private static func steps(_ rig: inout CameraRig, at uptimes: [Double]) -> [GeoCoordinate?] {
        uptimes.map { rig.stepWalk(uptime: $0) }
    }

    @Test func theGlobeTakesNoWalkingKeys() {
        var rig = Self.rig()
        let taken = rig.pressWalkKey(.forward, sprint: false, shortcut: false)
        #expect(!taken)
        rig.enterSky(Self.munich(), animated: false, uptime: 1)
        let reports = Self.steps(&rig, at: [1, 2])
        #expect(reports.allSatisfy { $0 == nil })
        #expect(rig.skyCamera == Self.munich())
    }

    @Test func aWalkInTheSkyViewIsReportedWhereItCameToRest() throws {
        var rig = Self.rig()
        rig.enterSky(Self.munich(), animated: false, uptime: 1)
        _ = rig.stepWalk(uptime: 1)
        let taken = rig.pressWalkKey(.forward, sprint: false, shortcut: false)
        #expect(taken)
        let walking = Self.steps(&rig, at: (1...30).map { 1 + Double($0) / 30 })
        rig.releaseWalkKey(.forward, sprint: false)
        let still = rig.stepWalk(uptime: 2.1)
        let settled = rig.stepWalk(uptime: 2.1 + SkyWalk.settleDelay)
        #expect(walking.allSatisfy { $0 == nil } && still == nil)
        let rested = try #require(settled)
        let camera = try #require(rig.skyCamera)
        #expect(rested == GeoCoordinate(latitude: camera.latitude, longitude: camera.longitude))
        #expect(abs(Self.metres(Self.munich(), camera) - SkyWalk.walkSpeed) < 0.05)
    }

    // Reported on the way out, the walk's station move would turn the flight around.
    @Test func leavingDropsAWalkNotYetReported() {
        var rig = Self.rig()
        rig.enterSky(Self.munich(), animated: false, uptime: 1)
        _ = rig.stepWalk(uptime: 1)
        _ = rig.pressWalkKey(.forward, sprint: false, shortcut: false)
        _ = rig.stepWalk(uptime: 1.05)
        rig.releaseWalkKey(.forward, sprint: false)
        rig.leaveSky(animated: false, uptime: 1.1)
        rig.enterSky(Self.munich(), animated: false, uptime: 1.2)
        let reports = Self.steps(&rig, at: [1.2, 2])
        #expect(reports.allSatisfy { $0 == nil })
    }
}
