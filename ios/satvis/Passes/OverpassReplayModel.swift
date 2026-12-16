import Foundation
import Observation
import SatvisCore
import SatvisData

/// How a replay's camera watches the overpass (ADR 0023): tracking the satellite chases its swath.
enum ReplayCamera: String, CaseIterable, Identifiable {
    case nadir, tracking, broadcast

    var id: Self { self }

    /// Its name on the replay bar.
    var label: String {
        switch self {
        case .nadir: "Nadir"
        case .tracking: "Tracking"
        case .broadcast: "Broadcast"
        }
    }

    /// What it does, as the replay bar's tooltip says it.
    var title: String {
        switch self {
        case .nadir: "Straight down on the station, north up"
        case .tracking: "Tracking the satellite from behind, over the swath it records"
        case .broadcast: "From beyond the station, turning with the satellite"
        }
    }

}

/// Overpass replay (ADR 0023): the satellite on, its granule layer on, the station in the
/// link, and the clock and camera as a plan says, so a replay is a link. It lasts while its
/// layer is on, wherever the layer is taken off. The web app's `useOverpassReplay`.
@MainActor
@Observable
final class OverpassReplayModel {
    /// A granule layer on the globe, and the satellite and instrument whose it is.
    struct LayerOn: Equatable {
        var layer: SatelliteDetails.GranuleLayer
        var satellite: String
        var instrument: String
    }

    /// A replay over a station, and the overpasses its bar steps through.
    struct Active {
        var on: LayerOn
        var station: String
        var stationID: UUID
        var point: GroundPoint
        /// By start: the recorded overpasses by day of the Passes table the replay was
        /// started from, or, opened from a link, its layer's over its station.
        var steps: [RecordedOverpass]
    }

    var target: GroundStation? { stationID.flatMap(session.passes.station) }
    var station: String { target?.displayName ?? "" }
    private var stationID: UUID? {
        didSet { originalPoint = point }
    }
    private var originalPoint: GroundPoint?
    private(set) var replayToken: String?
    /// A station whose newest overpass imaged by day the globe menu asked to replay: its
    /// panel replays it once its Passes table has listed what it records.
    var latestRequest: UUID?
    /// How the camera watches this replay and any after.
    private(set) var camera = ReplayCamera.nadir
    /// The steps a replay was started with from a Passes table.
    private var steps: [RecordedOverpass]?
    /// Counts the replays started from a pass's row or Last imaged: the Passes table
    /// scrolls to now after each, as the web app's after `replayRow` and
    /// `replayRecorded`, and not after the replay bar's steps or Exit.
    private(set) var started = 0
    /// A layer's overpasses by day over a station, as fetched for a replay opened from a link.
    private var listed: (key: String, steps: [RecordedOverpass])?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private unowned let session: Session

    init(session: Session) {
        self.session = session
    }

    func open(_ scene: SceneState) {
        if stationID != nil { session.endReplayCamera(returnView: false) }
        let linked = scene.replayTarget
        stationID =
            session.passes.stations.first { station in
                if let linked { return LinkStation(station) == linked }
                return station.displayName == scene.replayStation
            }?.id
        replayToken = stationID != nil && !scene.replayLayer.isEmpty ? scene.replayLayer : nil
        steps = nil
    }

    /// The replay's layer, otherwise the newest granule layer on.
    var layerOn: LayerOn? {
        let token = replayToken
        return session.instrumentImagery.granuleLayers.reversed().lazy.compactMap { drawn -> LayerOn? in
            guard token == nil || drawn.layer.token == token else { return nil }
            return drawn.satellite.flatMap { satellite in drawn.instrument.map { LayerOn(layer: drawn.layer, satellite: satellite, instrument: $0) } }
        }.first
    }

    private var point: GroundPoint? {
        stationID.flatMap(point)
    }

    private func point(of id: UUID) -> GroundPoint? {
        session.passes.station(id).map { GroundPoint(latitude: $0.latitude, longitude: $0.longitude) }
    }

    /// Whether the steps a replay was started with hold the layer and station on.
    private var isStepped: Bool {
        steps?.contains { $0.layer.token == layerOn?.layer.token && $0.stationID == stationID } ?? false
    }

    private var key: String? {
        guard let on = layerOn, let point, let stationID else {
            return nil
        }
        return "\(on.layer.token)|\(stationID)|\(station)|\(point.latitude)|\(point.longitude)"
    }

    /// The replay on, once its steps are known.
    var active: Active? {
        guard let on = layerOn, let point, let stationID else {
            return nil
        }
        if isStepped, let steps {
            return Active(on: on, station: station, stationID: stationID, point: point, steps: steps)
        }
        if let listed, listed.key == key {
            return Active(on: on, station: station, stationID: stationID, point: point, steps: listed.steps)
        }
        return nil
    }

    /// Keeps a replay opened from a link listed, and ends one whose layer went off, until cancelled.
    func watch() async {
        for await (key, on, tokens) in Observations({ (self.key, self.layerOn, self.session.instrumentImagery.tokens) }) {
            asking?.cancel()
            let layerRemoved = replayToken.map { !tokens.contains($0) } ?? false
            if stationID != nil && (point == nil || point != originalPoint || layerRemoved) {
                end(returnView: false)
                continue
            }
            if let steps {
                let current = steps.filter { $0.isOver(session.passes.station($0.stationID)) }
                if current.count != steps.count { self.steps = current }
            }
            guard let key, let on, let point, let stationID, tokens.contains(on.layer.token) else { continue }
            if replayToken == nil {
                replayToken = on.layer.token
                continue
            }
            guard !isStepped, listed?.key != key else {
                continue
            }
            let station = station
            asking = Task {
                let overpasses = await StationListings.shared.overpasses(on.layer, point: point)
                guard !Task.isCancelled else {
                    return
                }
                let steps = (overpasses ?? []).filter(\.isDay).map {
                    RecordedOverpass(pair: key, satellite: on.satellite, station: station, stationID: stationID, point: point, layer: on.layer, overpass: $0)
                }
                listed = (key, steps)
            }
        }
    }

    /// When the granule layer on has granules by day, a day either side of the clock, which
    /// the timeline shades: the clock outside them shows nothing new.
    private(set) var sensed: [Overpass] = []

    /// Clock milliseconds between listings of the spans afresh.
    private static let sensedBucketMs = 6 * 3_600_000.0
    /// Seconds before spans the catalogue did not answer for are asked again.
    private static let sensedRetry: TimeInterval = 60

    /// Keeps `sensed` listed around the clock, until cancelled.
    func watchSensed() async {
        var asked: (token: String, bucket: Double)?
        var failedAt: Date?
        while !Task.isCancelled {
            let token = layerOn?.layer.token
            let bucket = (session.clock.now() / Self.sensedBucketMs).rounded(.down)
            if token != asked?.token {
                // The clock moving on keeps the spans until the new ones come; another layer does not.
                sensed = []
            }
            let due = failedAt.map { Date().timeIntervalSince($0) >= Self.sensedRetry } ?? true
            if let token, let layer = layerOn?.layer, token != asked?.token || bucket != asked?.bucket || (failedAt != nil && due) {
                asked = (token, bucket)
                let overpasses = await GranuleService.shared.orbitOverpasses(
                    layer, around: (bucket + 0.5) * Self.sensedBucketMs, now: Date().timeIntervalSince1970 * 1000)
                if layerOn?.layer.token == token {
                    failedAt = overpasses == nil ? Date() : nil
                    if let overpasses {
                        sensed = overpasses
                    }
                }
            } else if token == nil {
                asked = nil
                failedAt = nil
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Starts a replay of `first`, in place of the one on, its bar stepping through `steps`.
    func start(_ first: RecordedOverpass, steps: [RecordedOverpass]) {
        replayStep(first, multiplier: 30, starting: steps)
    }

    /// Goes to another of the replay's steps, at the speed the clock runs.
    func step(to: RecordedOverpass) {
        replayStep(to, multiplier: session.clock.clock.multiplier)
    }

    /// Turns `to`'s satellite and layer on in place of the replay's, and replays it at `multiplier`.
    private func replayStep(_ to: RecordedOverpass, multiplier: Double, starting steps: [RecordedOverpass]? = nil) {
        guard to.isOver(session.passes.station(to.stationID)) else { return }
        if let steps {
            session.keepViewBeforeReplay()
            self.steps = steps
        }
        if let before = replayToken, before != to.layer.token {
            session.instrumentImagery.show(before, false)
        }
        if let entry = session.catalog.loadedEntry(named: to.satellite) {
            session.catalog.activate(entry)
        }
        session.instrumentImagery.show(to.layer.token, true)
        replayToken = to.layer.token
        stationID = to.stationID
        var plan = OverpassReplay.stationReplay(start: to.overpass.start, station: to.point, satellite: to.satellite)
        plan.multiplier = multiplier
        session.replay(plan, camera: camera)
    }

    /// Watches the replay on from `camera`, and any replay after.
    func watch(from camera: ReplayCamera) {
        self.camera = camera
        if let active {
            session.aimReplay(satellite: active.on.satellite, centre: active.point, camera: camera)
        }
    }

    /// Takes the replay's layer off, and no other; with `returnView` the camera flies back
    /// to where it was when the replay started, else it stays. The clock is the caller's.
    func stop(returnView: Bool) {
        if let token = replayToken {
            session.instrumentImagery.show(token, false)
        }
        end(returnView: returnView)
    }

    private func end(returnView: Bool) {
        stationID = nil
        replayToken = nil
        steps = nil
        session.endReplayCamera(returnView: returnView)
    }

    /// Replays an overpass recorded by day with its granules, the replay bar stepping
    /// through the table's others, `all`.
    func replay(_ entry: RecordedOverpass, among all: [RecordedOverpass]) {
        start(entry, steps: RecordedOverpass.replaySteps(all, started: entry))
        started += 1
    }

    /// Replays a pass over its station: one recorded by day as `replay(_:among:)`; any other
    /// stops the replay, whose granules are of another pass.
    func replay(_ pass: Pass, recorded entry: RecordedOverpass?, among all: [RecordedOverpass]) {
        if let entry, entry.isDay {
            replay(entry, among: all)
            return
        }
        guard let point = point(of: pass.stationID) else {
            return
        }
        stop(returnView: false)
        session.replay(OverpassReplay.stationReplay(start: pass.start, station: point, satellite: pass.satelliteName), camera: camera)
        started += 1
    }
}
