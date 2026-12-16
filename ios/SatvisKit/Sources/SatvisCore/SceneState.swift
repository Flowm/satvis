import Foundation

/// A scene, what a link shows (CONTEXT.md, Bookmarks), in the app's own terms:
/// `LinkState` is the same in the wire's. Not `Scene`, which SwiftUI and the
/// benchmark's scenes already name.
public struct SceneState: Sendable, Equatable {
    /// Which groups and satellites are switched on.
    public var activation: Activation
    /// What of each satellite is drawn.
    public var components: SatelliteComponents
    /// The stations the link carries, which visit: shown and predicted for, saved
    /// only on the user's word.
    public var stations: [LinkStation]
    /// The selected station, written into a shared link alone: of the saved
    /// stations, which are often where the user lives, only the one being shared.
    /// Never read from a link.
    public var selectedStation: LinkStation?
    /// Whether the sky view is up (ADR 0003).
    public var sky: Bool
    /// The globe's projection; in the sky view the one it goes back to, which a
    /// link does not carry, so a sky view's link reads 3D.
    public var projection: GlobeProjection
    /// The station the sky view stands on, a link's first: written first, and read
    /// as the first of a sky view's link.
    public var observer: LinkStation?
    /// The tracked satellite, by name.
    public var tracked: String?
    /// How a pass is found.
    public var overpassMode: OverpassMode
    /// The imagery a link names (`MapLayers`): the app draws its base map, where it
    /// is one of its own, and keeps the rest for the links it writes.
    public var layers: MapLayers
    /// The instrument imagery drawn on the globe, each `provider:layer` (ADR 0020).
    public var imagery: [String]
    /// The replay station's label and optional occurrence number (ADR 0023).
    public var replayStation: String
    /// Resolve against the link before the device's saved stations join the list.
    public var replayTarget: LinkStation? {
        guard !replayStation.isEmpty else { return nil }
        return Self.replayReferences(stations).first { $0.reference == replayStation }?.station
    }

    private static func replayReferences(_ stations: [LinkStation]) -> [(station: LinkStation, reference: String)] {
        var counts: [String: Int] = [:]
        return stations.map { station in
            let label = station.name ?? Formats.coordinates(station.latitude, station.longitude)
            let occurrence = counts[label, default: 0] + 1
            counts[label] = occurrence
            return (station, occurrence == 1 ? label : "\(label)_\(occurrence)")
        }
    }
    public var replayLayer: String
    /// Whether the globe follows Re:Earth's terrain.
    public var terrain: Bool
    /// The star map a link names; the app draws its `drawn`.
    public var starMap: StarMapName
    /// In the sky view, how the satellites that cannot be seen are drawn (ADR 0010).
    public var unseen: UnseenMode
    /// What the free camera holds still in (CONTEXT.md, Camera mode).
    public var cameraFrame: CameraFrame
    /// Drawable pixels per point: `1`, `1.5`, or `native` for the screen's own.
    public var pixelRatio: String
    /// Frames a second at most.
    public var frameRate: FrameRate
    /// The instant the clock is pinned at, nil while it is live.
    public var time: Date?
    /// The parameters the app does not show, kept to be written back.
    public var foreign: Foreign

    /// By default the web app's view before any preset (`LinkState.global`).
    public init(
        activation: Activation = Activation(), components: SatelliteComponents = [.point, .label], stations: [LinkStation] = [],
        selectedStation: LinkStation? = nil, sky: Bool = false, projection: GlobeProjection = .threeD, observer: LinkStation? = nil, tracked: String? = nil,
        overpassMode: OverpassMode = .elevation, layers: MapLayers = ["NaturalEarth"], imagery: [String] = [], replayStation: String = "", replayLayer: String = "",
        terrain: Bool = false,
        starMap: StarMapName = .tycho1K,
        unseen: UnseenMode = .dim,
        cameraFrame: CameraFrame = .fixed,
        pixelRatio: String = "native",
        frameRate: FrameRate = .sixty,
        time: Date? = nil, foreign: Foreign = Foreign()
    ) {
        self.activation = activation
        self.components = components
        self.stations = stations
        self.selectedStation = selectedStation
        self.sky = sky
        self.projection = projection
        self.observer = observer
        self.tracked = tracked
        self.overpassMode = overpassMode
        self.layers = layers
        self.imagery = imagery
        self.replayStation = replayStation
        self.replayLayer = replayLayer
        self.terrain = terrain
        self.starMap = starMap
        self.unseen = unseen
        self.cameraFrame = cameraFrame
        self.pixelRatio = pixelRatio
        self.frameRate = frameRate
        self.time = time
        self.foreign = foreign
    }

    /// What a link carries that the app does not show (ADR 0001's foreign
    /// parameters), written back as it came into every link the app makes. The
    /// performance and benchmark panels are kept among them, read with the web
    /// app's kinds (`fps`, `bench`, `benchscenes`), which the parity fixture holds.
    public struct Foreign: Sendable, Hashable {
        /// In the order the link carried them.
        public var query: LinkQuery

        /// The parameters as a link carried them, in order.
        public init(_ query: LinkQuery = LinkQuery()) {
            self.query = query
        }

        /// The performance panel, `fps`: hidden, compact, or its frame-time graph.
        public var fpsPanel: FPSPanel {
            get { value("fps").flatMap(FieldKind<FPSPanel>.enumeration.parse) ?? .off }
            set { setValue("fps", newValue == .off ? nil : newValue.rawValue) }
        }

        /// The benchmark panel, `bench`, and whether a link asks for a run.
        public var benchmarkMode: BenchmarkMode {
            get { value("bench").flatMap(FieldKind<BenchmarkMode>.enumeration.parse) ?? .off }
            set { setValue("bench", newValue == .off ? nil : newValue.rawValue) }
        }

        /// The scene ids a `bench=run` or `send` link measures, without the drift repeat;
        /// empty runs them all.
        public var benchmarkScenes: [String] {
            get { value("benchscenes").flatMap(FieldKind<[String]>.list.parse) ?? [] }
            set { setValue("benchscenes", newValue.isEmpty ? nil : FieldKind<[String]>.list.format(newValue)) }
        }

        /// Whether the performance panel shows, compact or as its graph.
        public var showsPerformance: Bool {
            get { fpsPanel != .off }
            set { fpsPanel = newValue ? (fpsPanel == .off ? .compact : fpsPanel) : .off }
        }

        /// Whether the benchmark panel shows.
        public var showsBenchmark: Bool {
            get { benchmarkMode != .off }
            set { benchmarkMode = newValue ? (benchmarkMode == .off ? .open : benchmarkMode) : .off }
        }

        /// Its last value: the one that decides, as the web app's store reads it.
        private func value(_ key: String) -> String? {
            query.items.last { $0.key == key }?.values.last ?? nil
        }

        /// Set at the end, as a link that never named it gets it; nil removes it.
        private mutating func setValue(_ key: String, _ value: String?) {
            if let index = query.items.firstIndex(where: { $0.key == key }), let value {
                query.items.removeAll { $0.key == key }
                query.items.insert(LinkQuery.Item(key: key, values: [value]), at: min(index, query.items.count))
                return
            }
            query.items.removeAll { $0.key == key }
            if let value {
                query.items.append(LinkQuery.Item(key: key, values: [value]))
            }
        }
    }

    /// The performance panel's states, as `fps` carries them.
    public enum FPSPanel: String, CaseIterable, Sendable {
        case off = "false"
        case compact = "true"
        case graph
    }

    /// The benchmark panel's states, as `bench` carries them (ADR 0016): `run`
    /// starts a run once the scene has loaded, `send` one that sends its report at
    /// the end, and both then read `open`, so the link does not spread.
    public enum BenchmarkMode: String, CaseIterable, Sendable {
        case off = "false"
        case open = "true"
        case run
        case send
    }

    /// The scene a link shows over its preset's `presetDefaults`, and the
    /// components it names in `elements`, which a budget crossed on the way does
    /// not switch off.
    public static func read(_ query: LinkQuery, presetDefaults: [String: String]) -> (scene: SceneState, named: SatelliteComponents) {
        let read = LinkCodec.read(query, defaults: LinkCodec.defaults(preset: presetDefaults))
        let state = read.state
        let components = SatelliteComponents(names: state.elements)
        let sky = state.scene == "Sky"
        let scene = SceneState(
            activation: Activation(enabledTags: Set(state.tags), enabledSatellites: Set(state.sats), disabledSatellites: Set(state.xsats)),
            components: components,
            stations: state.gs,
            sky: sky,
            projection: GlobeProjection(rawValue: state.scene) ?? .threeD,
            observer: sky ? state.gs.first : nil,
            tracked: state.track.isEmpty ? nil : state.track,
            overpassMode: state.overpass,
            layers: MapLayers(state.layers),
            imagery: state.imagery,
            replayStation: state.replay,
            replayLayer: state.replayLayer,
            terrain: state.terrain == "ReEarth",
            starMap: state.stars,
            unseen: state.unseen,
            cameraFrame: state.camera,
            pixelRatio: state.pixelRatio,
            frameRate: state.frameRate,
            time: state.time.flatMap(date(minuteISO:)),
            foreign: Foreign(read.foreign))
        return (scene, query.items.contains { $0.key == "elements" } ? components : [])
    }

    /// The scene as a link on `preset`, as the web app's address bar would hold
    /// it, writing only what differs from `presetDefaults`. Past a budget
    /// (`overBudget`) the default lacks the component, so a view showing it anyway
    /// says so (ADR 0001). The selected station goes in only `sharing`.
    public func link(preset: String?, presetDefaults: [String: String], overBudget: SatelliteComponents, sharing: Bool, replayTarget: LinkStation? = nil) -> Link {
        var defaults = LinkCodec.defaults(preset: presetDefaults)
        let over = Set(overBudget.names)
        defaults.elements.removeAll { over.contains($0) }
        var stations = stations
        if sharing, let selectedStation, !stations.contains(selectedStation) {
            stations.append(selectedStation)
        }
        // The sky view stands on a link's first station.
        if let observer {
            stations = [observer] + stations.filter { $0 != observer }
        }
        // Only stations already going into the link count. A saved station can be private.
        var reference = replayStation
        if let target = replayTarget ?? self.replayTarget {
            let references = Self.replayReferences(stations)
            if let match = references.first(where: { $0.station == target }) {
                reference = match.reference
            } else if references.contains(where: { $0.reference == replayStation }) {
                reference = ""
            }
        }
        let state = LinkState(
            elements: components.names,
            sats: Self.ordered(activation.enabledSatellites, like: defaults.sats),
            xsats: Self.ordered(activation.disabledSatellites, like: defaults.xsats),
            tags: Self.ordered(activation.enabledTags, like: defaults.tags),
            gs: stations,
            track: tracked ?? "",
            overpass: overpassMode,
            layers: layers.tokens,
            imagery: imagery,
            replay: reference,
            replayLayer: reference.isEmpty && !replayStation.isEmpty ? "" : replayLayer,
            terrain: terrain ? "ReEarth" : "None",
            stars: starMap,
            scene: sky ? "Sky" : projection.rawValue,
            unseen: unseen,
            camera: cameraFrame,
            pixelRatio: pixelRatio,
            frameRate: frameRate,
            time: time.map(minuteISO))
        return Link(preset: preset, query: LinkCodec.write(state, foreign: foreign.query, defaults: defaults))
    }

    /// The instant a link records for `clock` at the wall clock's `real`
    /// milliseconds: whenever it is off the present, as the deck's Live dot says
    /// (`sceneSync.ts`), so a shared link shows what the sender saw.
    public static func pinnedTime(of clock: SimulationClock, at real: Double) -> Date? {
        clock.isOffPresent(at: real) ? Date(timeIntervalSince1970: clock.time(at: real) / 1000) : nil
    }

    /// A set in the order its defaults list it, the rest after in name order, so
    /// that a view at its defaults writes none of them.
    private static func ordered(_ names: Set<String>, like defaults: [String]) -> [String] {
        defaults.filter(names.contains) + names.subtracting(defaults).sorted()
    }
}

extension LinkStation {
    /// A ground station as a link carries it.
    public init(_ station: GroundStation) {
        self.init(latitude: station.latitude, longitude: station.longitude, name: station.name)
    }
}

extension GroundStation {
    /// A link's station, under an id of its own.
    public init(_ station: LinkStation) {
        self.init(latitude: station.latitude, longitude: station.longitude, name: station.name)
    }
}
