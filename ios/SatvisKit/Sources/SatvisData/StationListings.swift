import Foundation
import SatvisCore

/// Passes and replay share one catalogue request per layer and point, even when
/// a bookmark gives the visiting station a fresh id.
@MainActor
public final class StationListings {
    private struct Query: Hashable {
        let layer: SatelliteDetails.GranuleLayer
        let point: GroundPoint
    }

    public static let lifetime: TimeInterval = 600
    private var ready: [Query: (until: Date, overpasses: [Overpass])] = [:]
    private var pending: [Query: Task<[Overpass]?, Never>] = [:]
    private var nextCleanup = Date.distantPast
    private let load: @MainActor (SatelliteDetails.GranuleLayer, GroundPoint) async -> [Overpass]?

    public init(load: @escaping @MainActor (SatelliteDetails.GranuleLayer, GroundPoint) async -> [Overpass]?) {
        self.load = load
    }

    public func overpasses(_ layer: SatelliteDetails.GranuleLayer, point: GroundPoint, now: Date = Date()) async -> [Overpass]? {
        if now >= nextCleanup {
            ready = ready.filter { $0.value.until > now }
            nextCleanup = now.addingTimeInterval(Self.lifetime)
        }
        let key = Query(layer: layer, point: point)
        if let listing = ready[key], listing.until > now { return listing.overpasses }
        if let task = pending[key] { return await task.value }
        // Closing either view must not cancel the other view's request.
        let task = Task { await load(layer, point) }
        pending[key] = task
        let answer = await task.value
        pending[key] = nil
        if let answer {
            ready[key] = (now.addingTimeInterval(Self.lifetime), answer)
        }
        return answer
    }
}
