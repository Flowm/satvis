import Metal

/// The heights, in pixels, the TV app offers to draw the globe at, which the system
/// scales to the screen's. In a link each is the `pixelratio` it comes to on the globe's
/// stage, and `native` is the one this Apple TV draws in time (`automatic`).
public enum TVResolution: Int, CaseIterable, Sendable {
    case hd = 1080
    case quadHD = 1440
    case ultraHD = 2160

    /// The highest whose frames take the GPU well under 16.7 ms, on a screen `lines` high.
    ///
    /// An iPad mini's A15, the 3rd generation's chip, takes 3.3 to 7.1 ms over the
    /// benchmark's scenes at 3.4 megapixels, nearly all of it by the pixel. That is up to 8 ms
    /// at 1440 lines and 17.5 at 2160. The A12 before it has about half its speed, and the
    /// A19 after it about twice. Estimates: no Apple TV has been measured.
    public static func automatic(lines: Int, device: (any MTLDevice)?) -> TVResolution {
        let drawn: TVResolution =
            if device?.supportsFamily(.apple9) == true {
                .ultraHD
            } else if device?.supportsFamily(.apple7) == true {
                .quadHD
            } else {
                .hd
            }
        return offered(lines: lines).last { $0.rawValue <= drawn.rawValue } ?? .hd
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
