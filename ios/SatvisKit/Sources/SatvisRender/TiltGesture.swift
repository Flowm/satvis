import Foundation

/// How far a drag tilts the free camera, as CesiumJS's `tilt3D` turns it about the
/// ground under the view's centre: towards the horizon for a drag up the view, at
/// its fastest rotate rate, 1.77π radians a whole view's height. On a touch screen
/// it is two fingers' drag, whose midpoint CesiumJS's pinch counts at a quarter.
public enum TiltGesture {
    static let radiansPerHeight = 1.77 * Double.pi
    static let pinchShare = 0.25

    /// Radians towards the horizon for a drag `points` down a view `height` points
    /// high, as UIKit and SwiftUI measure it; `pinch` for two fingers' midpoint.
    public static func radians(dragDown points: Double, viewHeight height: Double, pinch: Bool) -> Double {
        guard points.isFinite, height > 0 else {
            return 0
        }
        return -points / height * radiansPerHeight * (pinch ? pinchShare : 1)
    }
}

/// A right drag's zoom on a Mac, as CesiumJS's: down the view brings the globe
/// nearer, five times the distance to the ground for a drag the view's whole
/// height (its `zoomFactor`), taken evenly in the logarithm, so that as far back
/// up returns it where it was.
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
