import Foundation

/// How far a drag tilts the free camera, as CesiumJS's `tilt3D` at its fastest rate:
/// a touch screen's two-finger drag counts at a quarter, as CesiumJS's pinch does.
public enum TiltGesture {
    static let radiansPerHeight = 1.77 * Double.pi
    static let pinchShare = 0.25

    /// Radians towards the horizon for a drag `points` down a view `height` points high.
    public static func radians(dragDown points: Double, viewHeight height: Double, pinch: Bool) -> Double {
        guard points.isFinite, height > 0 else {
            return 0
        }
        return -points / height * radiansPerHeight * (pinch ? pinchShare : 1)
    }
}

/// A right drag's zoom on a Mac, as CesiumJS's: nearer down the view, evenly in the
/// logarithm by its `zoomFactor`, so as far back up returns it where it was.
public enum DragZoom {
    static let zoomFactor = 5.0

    /// The pinch's scale for a drag `points` down a view `height` points high.
    public static func scale(dragDown points: Double, viewHeight height: Double) -> Double {
        guard points.isFinite, height > 0 else {
            return 1
        }
        return exp(zoomFactor * points / height)
    }
}
