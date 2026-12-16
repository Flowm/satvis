import CoreGraphics
import Foundation
import SatvisCore
import Testing
import simd

@testable import SatvisRender

/// The free camera as CesiumJS's: tilted, brought down to the ground, and in the rig.
@Suite struct FreeCameraTests {
    private static let degree = Double.pi / 180
    private static let aspectRatio = 390.0 / 844
    private static let viewSize = CGSize(width: 390, height: 844)
    /// 2026-10-03, in UTC milliseconds.
    private static let time = 1_791_000_000_000.0
    /// Over the Zugspitze, straight down from 5 km above the ellipsoid.
    private static let alps = OrbitCamera(latitude: 47.42 * degree, longitude: 10.99 * degree, range: 5_000)

    private static func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within metres: Double) -> Bool {
        simd.distance(a, b) < metres
    }

    @discardableResult
    private static func frame(_ rig: inout CameraRig, at uptime: Double, target: SIMD3<Double>? = nil, ground: Double = 0) -> CameraPose? {
        rig.pose(uptime: uptime, time: time, model: { _ in .noModel }, target: { _, _ in target }, groundHeight: { _ in ground })
    }

    @Test func looksStraightDownUntilTilted() {
        let camera = OrbitCamera.home(aspectRatio: Self.aspectRatio)
        let pose = camera.pose()
        #expect(camera.tilt == 0 && pose.back == camera.up)
        #expect(Self.near(pose.position, camera.up * camera.radius, within: 1e-6))
        #expect(Self.near(camera.pivot, camera.up * ellipsoidRadius(along: camera.up), within: 1e-6))
        #expect(pose.near == 1)
    }

    @Test func tiltsAboutThePivotFromStraightDownToTheHorizon() {
        var camera = Self.alps
        for tilt in [0.3, 0.9, 1.4] {
            camera.tilt = tilt
            let pose = camera.pose()
            #expect(abs(simd.distance(pose.position, camera.pivot) - camera.range) < 1e-6)
            #expect(simd.distance(normalize(camera.pivot - pose.position), -pose.back) < 1e-9)
            #expect(abs(acos(dot(pose.back, camera.up)) - tilt) < 1e-9)
            #expect(abs(dot(pose.right, camera.up)) < 1e-12)
            #expect(abs(dot(cross(pose.right, pose.up), pose.back) - 1) < 1e-12)
        }
        camera.tilt(by: 10)
        #expect(camera.tilt == OrbitCamera.maximumTilt)
        #expect(abs(dot(camera.pose().back, camera.up)) < 1e-12)
        camera.tilt(by: -10)
        #expect(camera.tilt == 0)
        camera.tilt = 1
        #expect(geodeticPosition(camera.position).latitude < geodeticPosition(camera.pivot).latitude)
    }

    // As CesiumJS's tilt3D: 1.77π radians a view's height, a quarter of that for a pinch.
    @Test func tiltsTowardsTheHorizonForADragUp() {
        #expect(TiltGesture.radians(dragDown: -844, viewHeight: 844, pinch: false) == 1.77 * .pi)
        #expect(abs(TiltGesture.radians(dragDown: 100, viewHeight: 844, pinch: true) * 4 - TiltGesture.radians(dragDown: 100, viewHeight: 844, pinch: false)) < 1e-12)
        #expect(TiltGesture.radians(dragDown: .nan, viewHeight: 844, pinch: false) == 0)
        #expect(TiltGesture.radians(dragDown: 10, viewHeight: 0, pinch: false) == 0)
    }

    // By CesiumJS's zoom factor of 5: a fifth of the view's height zooms in by e.
    @Test func zoomsByARightDrag() {
        #expect(abs(DragZoom.scale(dragDown: 844.0 / 5, viewHeight: 844) - M_E) < 1e-12)
        #expect(abs(DragZoom.scale(dragDown: 120, viewHeight: 844) * DragZoom.scale(dragDown: -120, viewHeight: 844) - 1) < 1e-12)
        #expect(DragZoom.scale(dragDown: .infinity, viewHeight: 844) == 1)
    }

    @Test func pinchesDownToAMetreOverTheGround() {
        var camera = Self.alps
        var steps: [Double] = []
        for _ in 0..<20 {
            let before = camera.range
            camera.zoom(by: 2)
            steps.append(before - camera.range)
        }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $1 <= $0 })
        #expect(steps[10] < 3)
        #expect(camera.range == OrbitCamera.minimumRange)
        #expect(abs(geodeticPosition(camera.position).height - 1) < 0.01)
        #expect(camera.pose().near < 1)
    }

    // Terrain loaded under a view leaves the pivot under the ground.
    @Test(arguments: [0.0, 0.5, 1.2])
    func pivotsOnTheGroundUnderTheCentre(tilt: Double) {
        var camera = Self.alps
        camera.tilt = tilt
        camera.range = 20_000
        let before = camera.pose()
        camera.pivotOnGround { _ in 2_962 }
        let after = camera.pose()
        #expect(Self.near(after.position, before.position, within: 1e-3))
        #expect(simd.distance(after.back, before.back) < 1e-6)
        #expect(abs(geodeticPosition(camera.pivot).height - 2_962) < 0.2)
        #expect(abs(camera.elevation - 2_962) < 1)
        let gap = camera.range
        camera.zoom(by: 2)
        #expect(abs(camera.range - gap / 2) < 1e-9)
        let moved = camera
        camera.pivotOnGround { _ in 2_962 }
        camera.pivotOnGround { _ in nil }
        #expect(camera == moved)
    }

    @Test func leavesAPivotOnTheEllipsoidAlone() {
        var camera = OrbitCamera.home(aspectRatio: Self.aspectRatio)
        let home = camera
        camera.pivotOnGround { _ in 0 }
        #expect(camera == home)
    }

    @Test func liftsTheEyeOutOfTheGround() {
        var camera = Self.alps
        camera.range = 3_000
        camera.tilt = 85 * Self.degree
        let pivot = camera.pivot
        let ground = 1_200.0
        #expect(geodeticPosition(camera.position).height < ground)
        camera.keepAboveGround { _ in ground }
        #expect(abs(geodeticPosition(camera.position).height - (ground + OrbitCamera.groundClearance)) < 0.01)
        #expect(camera.pivot == pivot && camera.tilt < 85 * Self.degree && camera.range > 3_000)
        #expect(simd.distance(normalize(pivot - camera.position), -camera.pose().back) < 1e-9)
        let lifted = camera
        camera.keepAboveGround { _ in ground }
        #expect(camera == lifted)
        var low = Self.alps
        low.range = 0.5
        low.keepAboveGround { _ in nil }
        #expect(abs(geodeticPosition(low.position).height - OrbitCamera.groundClearance) < 0.01)
    }

    // Foreshortened by 1 / cos(tilt): twice as far at 60°, at most ten times.
    @Test func dragsTheGroundAheadFurtherWhenTilted() {
        func moved(tilt: Double) -> Double {
            var camera = Self.alps
            camera.tilt = tilt
            let start = camera.pivot
            camera.pan(by: SIMD2(0, 10), longerSide: 844)
            #expect(geodeticPosition(camera.pivot).latitude > geodeticPosition(start).latitude)
            return simd.distance(camera.pivot, start)
        }
        #expect(abs(moved(tilt: 60 * Self.degree) / moved(tilt: 0) - 2) < 1e-3)
        #expect(abs(moved(tilt: OrbitCamera.maximumTilt) / moved(tilt: 0) - 10) < 1e-2)
    }

    @Test func takesOverAHeldPoseAsItIs() {
        var camera = Self.alps
        camera.tilt = 0.8
        camera.heading = 2.5
        camera.range = 40_000
        let pose = camera.pose()
        let facing = OrbitCamera.facing(pose)
        #expect(Self.near(facing.position, pose.position, within: 1e-3))
        #expect(simd.distance(facing.pose().back, pose.back) < 1e-9 && simd.distance(facing.pose().up, pose.up) < 1e-9)
        #expect(abs(remainder(facing.heading - 2.5, 2 * .pi)) < 1e-9 && abs(facing.tilt - 0.8) < 1e-9)
    }

    @Test func tiltsOnlyTheFreeCameraOverTheGlobe() throws {
        var rig = CameraRig()
        rig.resize(aspectRatio: Self.aspectRatio)
        Self.frame(&rig, at: 0)
        #expect(rig.canTilt)
        rig.tilt(by: 0.5)
        #expect(rig.orbitCamera?.tilt == 0.5)

        rig.track("25544", animated: false, uptime: 1) { _ in .noModel }
        #expect(!rig.canTilt)
        rig.tilt(by: 0.5)
        rig.stopTracking(animated: false, uptime: 2)
        #expect(rig.orbitCamera?.tilt == 0.5)

        rig.setProjection(.twoD, animated: false)
        rig.showProjection()
        #expect(!rig.canTilt)
        rig.tilt(by: 0.5)
        rig.setProjection(.threeD, animated: false)
        rig.showProjection()
        // Back from the map straight down.
        #expect(rig.orbitCamera?.tilt == 0)

        rig.enterSky(SkyCamera(latitude: 46.5935, longitude: 7.9091), animated: false, uptime: 3)
        #expect(!rig.canTilt)
    }

    @Test func keepsTheCentreOfATiltedViewOnTheMap() throws {
        var rig = CameraRig()
        rig.resize(aspectRatio: Self.aspectRatio)
        Self.frame(&rig, at: 0)
        rig.fly(to: CameraView(globe: Self.alps, map: nil), animated: false, uptime: 1)
        rig.tilt(by: 1)
        let tilted = try #require(rig.orbitCamera)
        rig.setProjection(.twoD, animated: false)
        let map = try #require(rig.mapCamera)
        #expect(map.latitude == tilted.latitude && map.longitude == tilted.longitude && map.heading == tilted.heading)
        #expect(abs(map.span - MapCamera.span(atAltitude: tilted.range)) < 1e-6)
        rig.setProjection(.threeD, animated: false)
        let back = try #require(rig.orbitCamera)
        #expect(back.tilt == 0 && abs(back.range - tilted.range) < 1e-6)
    }

    @Test func fliesHomeStraightDownFromATiltedView() throws {
        var rig = CameraRig()
        rig.resize(aspectRatio: Self.aspectRatio)
        Self.frame(&rig, at: 0)
        rig.fly(to: CameraView(globe: Self.alps, map: nil), animated: false, uptime: 1)
        rig.tilt(by: 1.2)
        Self.frame(&rig, at: 1)
        rig.flyHome(animated: true, uptime: 2)
        let partway = try #require(Self.frame(&rig, at: 2.75))
        #expect(simd.length(partway.position) > simd.length(Self.alps.position))
        Self.frame(&rig, at: 3.6)
        let landed = try #require(rig.orbitCamera)
        let home = OrbitCamera.home(aspectRatio: Self.aspectRatio)
        #expect(landed.tilt == 0 && abs(landed.range - home.range) < 1e-3)
        #expect(abs(landed.latitude - home.latitude) < 1e-9 && abs(landed.longitude - home.longitude) < 1e-9)
    }

    @Test func goesBackToTheTiltedViewTrackingBeganFrom() throws {
        var rig = CameraRig()
        rig.resize(aspectRatio: Self.aspectRatio)
        Self.frame(&rig, at: 0)
        rig.fly(to: CameraView(globe: Self.alps, map: nil), animated: false, uptime: 1)
        rig.tilt(by: 0.9)
        let before = try #require(Self.frame(&rig, at: 1))
        let free = try #require(rig.orbitCamera)
        rig.track("25544", animated: true, uptime: 2) { _ in .noModel }
        Self.frame(&rig, at: 2 + PoseFlight.duration, target: SIMD3(7_000_000, 0, 0))
        rig.stopTracking(animated: true, uptime: 5)
        #expect(rig.orbitCamera == free)
        let end = try #require(Self.frame(&rig, at: 5 + PoseFlight.duration))
        #expect(Self.near(end.position, before.position, within: 1e-3) && simd.distance(end.back, before.back) < 1e-9)
    }

    @Test func keepsTheFreeCameraOverTheTerrain() throws {
        var rig = CameraRig()
        rig.resize(aspectRatio: Self.aspectRatio)
        Self.frame(&rig, at: 0)
        rig.fly(to: CameraView(globe: Self.alps, map: nil), animated: false, uptime: 1)
        let summit = 2_962.0
        for _ in 0..<10 {
            rig.zoom(by: 2, groundHeight: { _ in summit })
            Self.frame(&rig, at: 2, ground: summit)
        }
        let pose = try #require(Self.frame(&rig, at: 3, ground: summit))
        let height = geodeticPosition(pose.position).height
        #expect(height >= summit + OrbitCamera.groundClearance - 1e-6 && height < summit + 5)
        rig.tilt(by: 1, groundHeight: { _ in summit })
        let tilted = try #require(Self.frame(&rig, at: 4, ground: summit))
        #expect(geodeticPosition(tilted.position).height >= summit + OrbitCamera.groundClearance - 1e-6)
    }

    // From a metre over the equator, a satellite set behind the horizon is hidden
    // though its line of sight clears a sphere of the polar radius.
    @Test func picksNothingSetBehindTheHorizon() {
        let a = ellipsoidRadii.x
        let line = a - 5_000
        let eye = SIMD3(line, -((a + 1).squared - line.squared).squareRoot(), 0)
        let satellite = SIMD3(line, ((a + 400_000).squared - line.squared).squareRoot(), 0)
        #expect(isHiddenByEarth(satellite, from: eye))
        #expect(!isHiddenByEarth(SIMD3(a + 400_000, 0, 0), from: SIMD3(a + 1, 0, 0)))
    }
}

extension Double {
    fileprivate var squared: Double { self * self }
}
