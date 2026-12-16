import simd

/// Mirrors `FrameUniforms` in Shaders/Common.msl field for field: SIMD3<Float> and
/// Metal's float3 are both 16 bytes, so the layouts agree.
struct FrameUniforms {
    var viewProjection: simd_float4x4
    var inverseViewProjection: simd_float4x4
    var fixedToTEME: simd_float3x3
    var cameraHigh: SIMD3<Float>
    var cameraLow: SIMD3<Float>
    var cameraPosition: SIMD3<Float>
    var sunDirection: SIMD3<Float>
    var viewportSize: SIMD2<Float>
    var eyeHeight: Float
    var cameraDistance: Float
    var pointSize: Float
    /// Pixels per point: what a CSS pixel on the web is here.
    var pixelScale: Float
    /// How a satellite that cannot be seen is drawn in the sky view: 1 as usual,
    /// 0 hidden; 1 off the sky view too.
    var unseenOpacity: Float = 1
    /// Whether the observer's sky is dark, 1 or 0.
    var skyIsDark: Float = 0
    /// The tracked satellite from the eye, in double precision as the camera
    /// following it is.
    var focusRelative = SIMD3<Float>()
    /// Its index, or -1.
    var focus: Int32 = -1
    /// In 2D, the longitude and latitude at the view's centre, in radians, which
    /// the map is placed from.
    var mapCentre = SIMD2<Float>()
}

/// A double split into two floats whose sum keeps most of its precision: the high
/// part on a 65536 grid.
///
/// Ported from CesiumJS Core/EncodedCartesian3.js. Copyright 2011-2024 CesiumJS
/// Contributors, Apache License 2.0 (Shaders/LICENSE.CesiumJS.md). Changed for
/// satvis: rewritten in Swift.
func encode(_ value: Double) -> (high: Float, low: Float) {
    let high = value >= 0 ? (value / 65536).rounded(.down) * 65536 : -((-value / 65536).rounded(.down) * 65536)
    return (Float(high), Float(value - high))
}

func encode(_ value: SIMD3<Double>) -> (high: SIMD3<Float>, low: SIMD3<Float>) {
    let (x, y, z) = (encode(value.x), encode(value.y), encode(value.z))
    return (SIMD3(x.high, y.high, z.high), SIMD3(x.low, y.low, z.low))
}

/// WGS84, in metres.
let ellipsoidRadii = SIMD3<Double>(6378137.0, 6378137.0, 6356752.3142451793)

/// Metres from `origin` along the unit `direction` to the ellipsoid, its radii
/// lengthened by `height`; nil where it misses, or lies behind.
func distanceToEllipsoid(from origin: SIMD3<Double>, along direction: SIMD3<Double>, raisedBy height: Double = 0) -> Double? {
    // In a frame where the ellipsoid is the unit sphere.
    let radii = ellipsoidRadii + height
    let o = origin / radii
    let d = direction / radii
    let (a, b, c) = (dot(d, d), 2 * dot(d, o), dot(o, o) - 1)
    let discriminant = b * b - 4 * a * c
    guard discriminant >= 0 else {
        return nil
    }
    let near = (-b - discriminant.squareRoot()) / (2 * a)
    return near > 0 ? near : nil
}

/// Metres from the Earth's centre to the ellipsoid along the unit `direction`.
func ellipsoidRadius(along direction: SIMD3<Double>) -> Double {
    let (a, b) = (ellipsoidRadii.x, ellipsoidRadii.z)
    return 1 / ((direction.x * direction.x + direction.y * direction.y) / (a * a) + direction.z * direction.z / (b * b)).squareRoot()
}
