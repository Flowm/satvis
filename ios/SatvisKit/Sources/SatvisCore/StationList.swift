import Foundation

/// Where the station list and the overpass mode are kept: in `UserDefaults`, on
/// the device and synced nowhere, as stations are often where the user lives.
public struct StationStorage {
    /// The keys existing installs saved them under.
    private static let stationsKey = "groundStations"
    private static let modeKey = "overpassMode"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The saved stations as JSON, as `[GroundStation]` encodes them; nil before
    /// any were saved.
    func stationData() -> Data? {
        defaults.data(forKey: Self.stationsKey)
    }

    /// Keeps `data` as the saved stations.
    func setStationData(_ data: Data) {
        defaults.set(data, forKey: Self.stationsKey)
    }

    /// The stations as last saved, read one at a time, so one that does not
    /// decode drops alone rather than the list, which the next edit would then
    /// keep empty. One saved before stations had ids gets a new one on every
    /// read, until `StationList` saves it back.
    public func stations() -> [GroundStation] {
        stationData().map { data in
            GroundStations.normalized(Lenient<GroundStation>.array(from: data))
        } ?? []
    }

    /// Keeps `stations` as the saved ones.
    public func saveStations(_ stations: [GroundStation]) {
        guard let data = try? JSONEncoder().encode(stations) else {
            return
        }
        setStationData(data)
    }

    /// The overpass mode as last saved: by elevation until one is.
    public var mode: OverpassMode {
        defaults.string(forKey: Self.modeKey).flatMap(OverpassMode.init(rawValue:)) ?? .elevation
    }

    /// Keeps the overpass mode.
    public func saveMode(_ mode: OverpassMode) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
    }

    /// The stations and mode as last saved, for predicting with no model about:
    /// in a background refresh.
    public var passSettings: PassStore.Settings {
        PassStore.Settings(stations: stations(), mode: mode)
    }
}

/// The user's ground stations and those a link brought, every edit kept in the
/// storage as it is made.
public struct StationList {
    /// The user's stations, kept.
    public private(set) var saved: [GroundStation]
    /// Stations a link brought, shown with this view until one is saved.
    public private(set) var visiting: [GroundStation] = []
    /// Every station shown: the saved ones, then the visiting ones that are not
    /// among them.
    public var shown: [GroundStation] { saved + visiting }
    /// Where every edit is kept as it is made.
    private let storage: StationStorage

    /// The name the device's position is saved under, as on the web.
    public static let geolocation = "Geolocation"

    /// The stations as last saved in `storage`, with no visits.
    public init(storage: StationStorage) {
        self.storage = storage
        saved = storage.stations()
        // Stations read without ids are saved back with the ids they were
        // given, so that an id read once stays theirs.
        if let data = storage.stationData(), !String(decoding: data, as: UTF8.self).contains("\"id\"") {
            storage.saveStations(saved)
        }
    }

    /// Replaces the saved stations.
    public mutating func setSaved(_ stations: [GroundStation]) {
        let stations = GroundStations.normalized(stations)
        guard stations != saved else {
            return
        }
        saved = stations
        storage.saveStations(stations)
        combine()
    }

    /// Adds a station, and says which it became: the one already there when it
    /// is in the same place under the same name.
    @discardableResult
    public mutating func add(latitude: Double, longitude: Double, name: String? = nil) -> UUID? {
        let added = GroundStation(latitude: latitude, longitude: longitude, name: name)
        guard let place = GroundStations.normalized([added]).first.map(LinkStation.init) else {
            return nil
        }
        setSaved(saved + [added])
        return saved.first { LinkStation($0) == place }?.id
    }

    /// The device's position as the one saved station named "Geolocation", first in
    /// the list as on the web (src/modules/util/groundStationEdits.ts): the first of
    /// that name moved there, keeping its id, or one added, and any others of the
    /// name, which an edit can leave, dropped. Each look from where the user stands
    /// would otherwise leave a station behind.
    @discardableResult
    public mutating func setGeolocation(latitude: Double, longitude: Double) -> UUID? {
        var station = saved.first { $0.name == Self.geolocation } ?? GroundStation(latitude: latitude, longitude: longitude, name: Self.geolocation)
        station.latitude = latitude
        station.longitude = longitude
        setSaved([station] + saved.filter { $0.name != Self.geolocation })
        return saved.contains { $0.id == station.id } ? station.id : nil
    }

    /// Replaces the saved station with `station`'s id by `station`.
    public mutating func update(_ station: GroundStation) {
        setSaved(saved.map { $0.id == station.id ? station : $0 })
    }

    /// Moves the station with this id, saved or a link's, keeping its name and its
    /// place in the list: where a walk in the sky view came to rest, as the web's
    /// `repositionObserver`. A move within the coordinates' four decimals changes
    /// nothing.
    public mutating func relocate(_ id: UUID, latitude: Double, longitude: Double) {
        let moved = { (station: GroundStation) in
            station.id == id ? GroundStation(latitude: latitude, longitude: longitude, name: station.name, id: id) : station
        }
        if visiting.contains(where: { $0.id == id }) {
            visiting = GroundStations.normalized(visiting.map(moved))
            combine()
        }
        setSaved(saved.map(moved))
    }

    /// Moves a saved station into the place of `target`, which moves aside.
    public mutating func move(_ id: UUID, onto target: UUID) {
        guard let from = saved.firstIndex(where: { $0.id == id }),
            let to = saved.firstIndex(where: { $0.id == target }), from != to
        else {
            return
        }
        var stations = saved
        stations.insert(stations.remove(at: from), at: to)
        setSaved(stations)
    }

    /// Moves a saved station a place up (-1) or down (1), and not past either end.
    public mutating func move(_ id: UUID, by offset: Int) {
        guard let from = saved.firstIndex(where: { $0.id == id }), saved.indices.contains(from + offset) else {
            return
        }
        move(id, onto: saved[from + offset].id)
    }

    /// Drops a station, saved or a link's.
    public mutating func remove(_ id: UUID) {
        visiting.removeAll { $0.id == id }
        setSaved(saved.filter { $0.id != id })
    }

    /// Shows a link's stations with this view, without saving them.
    public mutating func setVisiting(_ stations: [GroundStation]) {
        visiting = GroundStations.normalized(stations)
        combine()
    }

    /// Keeps a visiting station among the user's own, under the same id, so what
    /// refers to it carries on.
    public mutating func save(_ id: UUID) {
        guard let station = visiting.first(where: { $0.id == id }) else {
            return
        }
        visiting.removeAll { $0.id == id }
        setSaved(saved + [station])
    }

    /// Drops the visiting stations in the place of a saved one.
    private mutating func combine() {
        let places = Set(saved.map(LinkStation.init))
        // A link's station in the place of a saved one is that one, not a visit:
        // kept as a visit, it would ride along in every link from then on, the
        // view kept at a background included, which is how a sky view on a saved
        // station would come back on the next launch.
        visiting.removeAll { places.contains(LinkStation($0)) }
    }
}
