import Foundation

/// The imagery a view names in `layers` (ADR 0001), as the web app's store keeps it
/// (`setLayers` in src/stores/cesium.ts): providers of the web app's whole registry,
/// each with its opacity, in z-order, and at most one base map. The app draws only its
/// own base maps (`BaseLayer`, ADR 0009), opaque; the rest is kept for the links it
/// writes, as a link's parameters the app does not show are.
public struct MapLayers: Sendable, Hashable, ExpressibleByArrayLiteral {
    /// In the wire's form, each `Name` or `Name_<alpha>`.
    public private(set) var tokens: [String]

    /// Without unknown providers and unusable opacities, and of the base maps only the
    /// last, which wins as toggling a base map does.
    public init(_ tokens: [String]) {
        let known = tokens.filter { parseLayer($0).map { LinkCodec.layers.contains($0.provider) } ?? false }
        let lastBase = known.lastIndex(where: Self.isBase)
        self.tokens = known.indices.filter { !Self.isBase(known[$0]) || $0 == lastBase }.map { known[$0] }
    }

    public init(arrayLiteral tokens: String...) {
        self.init(tokens)
    }

    /// The base map, where it is one the app draws.
    public var drawnBase: BaseLayer? {
        tokens.first(where: Self.isBase).flatMap { parseLayer($0).flatMap { BaseLayer(rawValue: $0.provider) } }
    }

    /// `base` first, under the overlays, in the place of the base map and its
    /// opacity: the web app's `setBaseLayer`.
    public func withBase(_ base: BaseLayer) -> MapLayers {
        MapLayers([base.rawValue] + tokens.filter { !Self.isBase($0) })
    }

    private static func isBase(_ token: String) -> Bool {
        parseLayer(token).map { LinkCodec.baseLayers.contains($0.provider) } ?? false
    }
}
