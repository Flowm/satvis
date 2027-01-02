import Metal

/// The heights, in pixels, the TV app offers to draw the globe at, which the system
/// scales to the screen's. In a link each is the `pixelratio` it comes to on the globe's
/// stage, and `native` is the one this Apple TV draws in time (`automatic`).
public enum TVResolution: Int, CaseIterable, Sendable {
    case hd = 1080
    case quadHD = 1440
    case ultraHD = 2160

    /// The highest that holds 60 frames a second, on a screen `lines` high.
    ///
    /// Measured on the 3rd generation (A15): at 2160 lines the benchmark's scenes take the
    /// GPU 6.8 to 14.2 ms, all in time but every active orbit, which 1080 misses too (29
    /// frames a second against 46). The A12 before it has about half its speed, which would
    /// take the sky view past 16.7 ms at any more than 1080; it has not been measured, nor
    /// has the A19 after.
    public static func automatic(lines: Int, device: (any MTLDevice)?) -> TVResolution {
        device?.supportsFamily(.apple8) == true ? offered(lines: lines).last ?? .hd : .hd
    }

    /// Those no higher than a screen of `lines`.
    public static func offered(lines: Int) -> [TVResolution] {
        allCases.filter { $0 == .hd || $0.rawValue <= lines }
    }

    /// The `pixelratio` it comes to on a stage `height` points high, to two places.
    public func ratio(stage height: Double) -> Double {
        (Double(rawValue) / height * 100).rounded() / 100
    }

    /// Drawable pixels to a point of the stage for a `pixelratio` value: a resolution's
    /// exactly, so its pixels are whole, and any other as it is, up to the screen's own.
    public static func pixelsPerPoint(_ ratio: String, stage height: Double, lines: Int, automatic: TVResolution) -> Double {
        guard let value = Double(ratio) else {
            return Double(automatic.rawValue) / height
        }
        let exact = allCases.first { $0.ratio(stage: height) == value }.map { Double($0.rawValue) / height }
        return min(exact ?? value, Double(max(lines, hd.rawValue)) / height)
    }
}
