import Foundation
import SatvisCore
import simd

/// The free camera over the globe, in the Earth-fixed frame, as CesiumJS's: it looks
/// at a point on the ground, the pivot, from `range` metres away, tilted from
/// straight down towards the horizon and turned by its heading. Straight down, it
/// looks at the centre of the Earth. Dragging moves the pivot, pinching the range,
/// twisting the heading about the pivot, and a tilt gesture the tilt.
struct OrbitCamera: Sendable, Equatable {
    /// Radians: the direction of the pivot from the Earth's centre, as the latitude
    /// and longitude whose ellipsoid normal points that way.
    var latitude: Double
    var longitude: Double
    /// Metres from the pivot to the eye.
    var range: Double
    /// Radians clockwise from north at the top of the screen.
    var heading: Double
    /// Radians from straight down towards the horizon.
    var tilt: Double
    /// Metres the pivot stands above the ellipsoid along its direction: the
    /// ground's, once a gesture has set it there (`pivotOnGround`).
    var elevation: Double

    /// CesiumJS's `minimumZoomDistance`: as near to the pivot as a pinch brings the eye.
    static let minimumRange = 1.0
    static let maximumRange = 100_000_000.0
    /// The horizon, as far as CesiumJS's tilt goes.
    static let maximumTilt = Double.pi / 2
    /// Metres the eye keeps over the ground under it: CesiumJS's
    /// `minimumZoomDistance`, which its collision detection keeps too.
    static let groundClearance = 1.0
    /// The least share of a drag up the screen the ground ahead is foreshortened to,
    /// so a tilted view does not race off towards the horizon.
    private static let minimumForeshortening = 0.1
    /// Metres the pivot may stand off the ground before a gesture moves it there.
    private static let pivotSlack = 0.1
    /// CesiumJS's default: the field of view across the longer side of the screen.
    static let fieldOfView = 60.0 * Double.pi / 180

    init(latitude: Double, longitude: Double, range: Double, heading: Double = 0, tilt: Double = 0, elevation: Double = 0) {
        self.latitude = latitude
        self.longitude = longitude
        self.range = range
        self.heading = heading
        self.tilt = tilt
        self.elevation = elevation
    }

    /// Where the web app opens (`CesiumController.setDefaultView`): above 25° N 15° E,
    /// far enough that the globe fills 82 % of the screen's narrow side.
    static func home(aspectRatio: Double) -> OrbitCamera {
        let distance = ellipsoidRadii.x / sin(0.82 * halfNarrowFieldOfView(aspectRatio: aspectRatio))
        let (latitude, longitude) = (25 * Double.pi / 180, 15 * Double.pi / 180)
        let ground = ellipsoidRadius(along: eastNorthUp(latitude: latitude, longitude: longitude).up)
        return OrbitCamera(latitude: latitude, longitude: longitude, range: distance - ground)
    }

    /// The pivot's direction from the Earth's centre.
    var up: SIMD3<Double> { eastNorthUp(latitude: latitude, longitude: longitude).up }

    /// Metres from the Earth's centre to the pivot.
    private var pivotRadius: Double { ellipsoidRadius(along: up) + elevation }

    /// What the camera looks at and turns about, in the fixed frame.
    var pivot: SIMD3<Double> { up * pivotRadius }

    var position: SIMD3<Double> { pose().position }

    /// Metres from the Earth's centre to the eye.
    var radius: Double { length(position) }

    /// The camera at `pose`'s eye, looking where it looks, about the point
    /// `distance` metres along its line of sight. Its roll is dropped: the screen's
    /// right is kept level at that point.
    init(pose: CameraPose, pivotDistance distance: Double) {
        let pivot = pose.position - distance * pose.back
        let up = normalize(pivot)
        latitude = asin(min(max(up.z, -1), 1))
        longitude = atan2(up.y, up.x)
        elevation = length(pivot) - ellipsoidRadius(along: up)
        range = distance
        let (east, north, _) = eastNorthUp(latitude: latitude, longitude: longitude)
        let level = pose.right - dot(pose.right, up) * up
        let right = length(level) > 1e-9 ? normalize(level) : east
        let screenUp = cross(up, right)
        heading = atan2(-dot(screenUp, east), dot(screenUp, north))
        tilt = min(max(atan2(-dot(pose.back, screenUp), dot(pose.back, up)), 0), Self.maximumTilt)
    }

    /// The camera `t` of the way from one to another, eased: the pivot along the
    /// great circle between them, the range evenly in its logarithm, the heading the
    /// shorter way round.
    static func between(_ from: OrbitCamera, _ to: OrbitCamera, t: Double) -> OrbitCamera {
        let eased = SkyFlight.ease(t)
        let unit = greatCircle(from: from.up, to: to.up, t: eased)
        return OrbitCamera(
            latitude: asin(min(max(unit.z, -1), 1)), longitude: atan2(unit.y, unit.x), range: logarithmicMix(from.range, to.range, t: eased),
            heading: headingMix(from.heading, to.heading, t: eased), tilt: from.tilt + (to.tilt - from.tilt) * eased,
            elevation: from.elevation + (to.elevation - from.elevation) * eased)
    }

    /// The screen's up and right at the pivot, as unit vectors in the fixed frame,
    /// level there.
    private var screenAxes: (up: SIMD3<Double>, right: SIMD3<Double>) {
        let (east, north, _) = eastNorthUp(latitude: latitude, longitude: longitude)
        let screenUp = cos(heading) * north - sin(heading) * east
        let screenRight = sin(heading) * north + cos(heading) * east
        return (screenUp, screenRight)
    }

    /// Nearer than 10 m to the pivot, the near plane comes in with the eye, which may
    /// be a metre off the ground.
    func pose() -> CameraPose {
        let (screenUp, screenRight) = screenAxes
        let near = min(1, range / 10)
        guard tilt != 0 else {
            return CameraPose(position: up * (pivotRadius + range), right: screenRight, up: screenUp, back: up, near: near)
        }
        // Turned about the screen's right through the pivot, the eye towards the bottom of the screen.
        let back = cos(tilt) * up - sin(tilt) * screenUp
        return CameraPose(position: pivot + range * back, right: screenRight, up: cos(tilt) * screenUp + sin(tilt) * up, back: back, near: near)
    }

    /// Half the field of view across the screen's narrower side.
    static func halfNarrowFieldOfView(aspectRatio: Double) -> Double {
        atan(tan(fieldOfView / 2) * min(aspectRatio, 1 / aspectRatio))
    }

    /// The field of view up the screen: the 60° spans the longer side.
    static func verticalFieldOfView(aspectRatio: Double) -> Double {
        aspectRatio > 1 ? 2 * atan(tan(fieldOfView / 2) / aspectRatio) : fieldOfView
    }

    /// Reversed-Z with no far plane: depth runs from 1 at the near plane to 0 at
    /// infinity, which a float spreads evenly enough to hold a metre at the near
    /// plane and the stars behind everything.
    static func projection(verticalFieldOfView: Double, aspectRatio: Double, near: Double = 1) -> simd_double4x4 {
        let f = 1 / tan(verticalFieldOfView / 2)
        return simd_double4x4(columns: (SIMD4(f / aspectRatio, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, 0, -1), SIMD4(0, 0, near, 0)))
    }

    /// Moves the pivot so the ground there follows a drag of `points`, right and down
    /// as UIKit measures them, on a view whose longer side is `longerSide` points:
    /// the side the field of view spans. Up the screen the ground ahead is
    /// foreshortened by the tilt.
    mutating func pan(by points: SIMD2<Double>, longerSide: Double) {
        guard points.isFinite, longerSide > 0 else {
            return
        }
        let radiansPerPoint = 2 * tan(Self.fieldOfView / 2) * range / (longerSide * pivotRadius)
        let ahead = points.y / max(cos(tilt), Self.minimumForeshortening)
        let (screenUp, screenRight) = screenAxes
        let target = up - (points.x * screenRight - ahead * screenUp) * radiansPerPoint
        let unit = normalize(target)
        latitude = min(max(asin(unit.z), -89.0 * .pi / 180), 89.0 * .pi / 180)
        longitude = atan2(unit.y, unit.x)
    }

    /// Nearer to the pivot for a scale above 1, along the line of sight: each step a
    /// share of the distance to the ground, as CesiumJS's zoom, so it slows as the
    /// ground comes near.
    mutating func zoom(by scale: Double) {
        guard scale.isFinite, scale > 0 else {
            return
        }
        range = min(max(range / scale, Self.minimumRange), Self.maximumRange)
    }

    /// Tilts the view towards the horizon about the pivot for positive `radians`,
    /// from straight down to the horizon. Ignores a gesture that is not finite.
    mutating func tilt(by radians: Double) {
        guard radians.isFinite else {
            return
        }
        tilt = min(max(tilt + radians, 0), Self.maximumTilt)
    }

    /// Keeps the camera where it was against the stars while the Earth turns from
    /// one Greenwich hour angle to another: back by as far, whichever way the
    /// clock went.
    mutating func holdInertial(from last: Double, to angle: Double) {
        longitude = remainder(longitude - remainder(angle - last, 2 * .pi), 2 * .pi)
    }

    /// A twist of `radians` clockwise on the screen turns the globe with the fingers,
    /// about the pivot. SwiftUI's RotateGesture reports NaN once two fingertips meet,
    /// and a NaN heading drew nothing until the app was relaunched: such a twist is
    /// ignored, as is a pinch, drag or tilt that is not finite.
    mutating func rotate(by radians: Double) {
        guard radians.isFinite else {
            return
        }
        heading += radians
    }

    /// Lifts the eye out of the ground, as CesiumJS's collision detection does: to
    /// `groundClearance` over the ground under it, by a smaller tilt and a longer
    /// range about the same pivot, so a gesture carries on from the view drawn.
    /// `groundHeight` is the ground's in metres at a place, nil where no terrain
    /// has loaded, where the ellipsoid stands in.
    mutating func keepAboveGround(_ groundHeight: (GeoCoordinate) -> Double?) {
        let eye = position
        let place = geodeticPosition(eye)
        let floor = (groundHeight(GeoCoordinate(place)) ?? 0) + Self.groundClearance
        // Within a millimetre, so the lift itself, a micrometre short, is not lifted again.
        guard place.height < floor - 0.001 else {
            return
        }
        // Up the pivot's direction, off the ground's normal by up to 0.19°.
        let up = self.up
        let normal = eastNorthUp(latitude: place.latitude, longitude: place.longitude).up
        let offset = eye - pivot
        let rise = dot(offset, up) + (floor - place.height) / dot(up, normal)
        let level = length(offset - dot(offset, up) * up)
        tilt = atan2(level, rise)
        range = (rise * rise + level * level).squareRoot()
    }

    /// Moves the pivot along the line of sight onto the ground, the eye and the view
    /// kept, as CesiumJS picks the ground under the screen's centre to tilt and zoom
    /// about: so a pinch slows as the ground comes near, whatever terrain has loaded
    /// since the pivot was set. `groundHeight` as `keepAboveGround` takes it.
    mutating func pivotOnGround(_ groundHeight: (GeoCoordinate) -> Double?) {
        func offGround(_ point: SIMD3<Double>) -> Double? {
            let place = geodeticPosition(point)
            return groundHeight(GeoCoordinate(place)).map { place.height - $0 }
        }
        guard let off = offGround(pivot), abs(off) > Self.pivotSlack else {
            return
        }
        let pose = pose()
        let direction = -pose.back
        // Where the line meets the ellipsoid raised to the ground, corrected by how far
        // off the ground the point it meets is: the raised ellipsoid is not quite a
        // surface of one height, and the ground changes along the line.
        var raised = elevation - off
        var distance: Double?
        for _ in 0..<5 {
            guard let along = distanceToEllipsoid(from: pose.position, along: direction, raisedBy: raised),
                let miss = offGround(pose.position + along * direction)
            else {
                break
            }
            distance = along
            guard abs(miss) > Self.pivotSlack else {
                break
            }
            raised -= miss
        }
        guard let distance else {
            return
        }
        let moved = OrbitCamera(pose: pose, pivotDistance: distance)
        // Past the pivot's horizon the ground met is a far slope's, not what is looked at.
        if moved.tilt < Self.maximumTilt {
            self = moved
        }
    }
}

extension SIMD2 where Scalar == Double {
    /// Whether neither coordinate is NaN or infinite, as a gesture's should be.
    var isFinite: Bool { x.isFinite && y.isFinite }
}
