import Foundation

/// The Graphics panel's frame rate, the web app's `framerate` (src/config/rendering.ts):
/// frames a second at most, or the screen's own.
public enum FrameRate: String, CaseIterable, Sendable {
    case thirty = "30"
    case sixty = "60"
    case max

    /// What the view is asked for: Max asks 120, which no screen exceeds, so that
    /// `preferredFramesPerSecond` gives the screen's own.
    public var framesPerSecond: Int {
        switch self {
        case .thirty: 30
        case .sixty: 60
        case .max: 120
        }
    }
}
