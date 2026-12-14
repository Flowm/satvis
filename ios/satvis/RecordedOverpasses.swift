import Foundation
import Observation
import SatvisCore

/// The overpasses the catalogues list for a panel's Passes table (ADR 0023): of every
/// active satellite with a granule layer over a selected station, or of a selected
/// satellite over every station, the last 30 days, whether or not a pass is predicted in
/// view. The table matches them to its rows, with whether their pictures have their pixels
/// and a replay of each. The web app's `useRecordedOverpasses`.
@MainActor
@Observable
final class RecordedOverpasses {
    /// A satellite's own granule layer over a station: what is asked about.
    struct Pair: Hashable {
        var satellite: String
        var station: String
        var stationID: UUID
        var layer: SatelliteDetails.GranuleLayer
        var point: GroundPoint

        var listing: Listing { Listing(layer: layer, point: point) }

        func entries(_ overpasses: [Overpass]) -> [RecordedOverpass] {
            overpasses.map {
                RecordedOverpass(pair: key, satellite: satellite, station: station, stationID: stationID, point: point, layer: layer, overpass: $0)
            }
        }

        var key: String { "\(satellite)|\(stationID)|\(station)|\(layer.token)|\(point.latitude)|\(point.longitude)" }
    }

    /// A bookmark gives visiting stations fresh ids each time. CMR only sees the layer and point.
    struct Listing: Hashable {
        var layer: SatelliteDetails.GranuleLayer
        var point: GroundPoint
    }

    /// By pair key, as each answers.
    private var byPair: [String: [RecordedOverpass]] = [:]
    private var asked: [String] = []
    /// The pictures' answer for each day granule of an overpass, by its id.
    private var pixels: [String: [Bool]] = [:]
    @ObservationIgnored private var askedPixels: Set<String> = []

    /// Every pair's overpasses as last listed, and when, shared by every table: a panel
    /// opened again within `relist` asks nothing.
    private static var listed: [Listing: (time: Date, overpasses: [Overpass])] = [:]
    /// Seconds a listing is kept: CMR lists a granule hours after it is sensed.
    private static let relist: TimeInterval = 600

    /// Every overpass listed, of every pair asked about.
    var recorded: [RecordedOverpass] {
        asked.flatMap { byPair[$0] ?? [] }
    }

    /// Whether `follow` is on these pairs, and every one has answered or failed to.
    func isSettled(for pairs: [Pair]) -> Bool {
        asked == pairs.map(\.key) && asked.allSatisfy { byPair[$0] != nil }
    }

    /// The newest overpass recorded by day, which the header button and Last imaged replay.
    var latest: RecordedOverpass? {
        recorded.filter(\.isDay).max { $0.overpass.start < $1.overpass.start }
    }

    /// The pairs of `satellites`' own granule layers over `stations`.
    static func pairs(satellites: [CatalogEntry], stations: [GroundStation]) -> [Pair] {
        satellites.flatMap { entry in
            SatelliteDetails.ownGranuleLayers(entry.record).flatMap { layer in
                stations.map {
                    Pair(satellite: entry.name, station: $0.displayName, stationID: $0.id, layer: layer, point: GroundPoint(latitude: $0.latitude, longitude: $0.longitude))
                }
            }
        }
    }

    /// Lists each pair's overpasses, those not listed within `relist`, and again each
    /// `relist`, until cancelled.
    func follow(_ pairs: [Pair]) async {
        asked = pairs.map(\.key)
        byPair = [:]
        while !Task.isCancelled {
            let date = Date()
            Self.listed = Self.listed.filter { date.timeIntervalSince($0.value.time) < Self.relist }
            let now = date.timeIntervalSince1970 * 1000
            await withTaskGroup(of: (Pair, [Overpass]?).self) { group in
                for pair in pairs {
                    if let cached = Self.listed[pair.listing] {
                        byPair[pair.key] = pair.entries(cached.overpasses)
                        continue
                    }
                    group.addTask { (pair, await GranuleService.shared.stationOverpasses(pair.layer, point: pair.point, now: now)) }
                }
                for await (pair, overpasses) in group where !Task.isCancelled {
                    // Not kept when it failed, so it is asked again; none for now, so the rest settle.
                    if let overpasses {
                        Self.listed[pair.listing] = (Date(), overpasses)
                        byPair[pair.key] = pair.entries(overpasses)
                    } else if byPair[pair.key] == nil {
                        byPair[pair.key] = []
                    }
                }
            }
            try? await Task.sleep(for: .seconds(Self.relist))
        }
    }

    /// What the overpass shows, once `ask` has had its pictures' answer.
    func imagery(of entry: RecordedOverpass) -> PassImagery {
        entry.imagery(pixels: pixels[entry.id])
    }

    /// Asks the pictures' provider about the overpass's day granules, the first time.
    func ask(_ entry: RecordedOverpass) async {
        guard entry.isDay, entry.layer.pictures != nil, askedPixels.insert(entry.id).inserted else {
            return
        }
        let granules = entry.overpass.granules.filter(\.isDay)
        var answers = Array(repeating: false, count: granules.count)
        await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, granule) in granules.enumerated() {
                group.addTask { (index, await GranuleService.shared.hasPixels(entry.layer, granule)) }
            }
            for await (index, has) in group {
                answers[index] = has
            }
        }
        pixels[entry.id] = answers
    }
}
