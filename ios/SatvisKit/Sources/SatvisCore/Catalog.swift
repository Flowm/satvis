import Foundation

/// One known satellite: the web app's `CatalogEntry`. A satellite served by two
/// groups is one entry carrying both groups' tags.
public struct CatalogEntry: Sendable, Hashable, Identifiable {
    /// `satnum|name`, the web app's identity; a custom satellite's `custom|satnum|name`.
    public let id: String
    public var record: GPRecord
    public var tags: Set<String>
    /// The groups that serve it, to load it again by.
    public var groups: Set<String> = []

    public var name: String { record.name }
    public var satnum: String { record.satnum }
}

/// The deduplicated registry of satellites across the loaded groups (CONTEXT.md,
/// Catalog).
public struct Catalog: Sendable {
    public private(set) var entries: [String: CatalogEntry] = [:]
    /// The entries by name, then by id: sorted when a satellite comes or goes,
    /// rather than once a list. Sorting 17,000 by name took 10 ms of an M4 Pro
    /// each time a satellite was switched on or tracked.
    private var byName: [CatalogEntry] = []

    public init() {}

    /// An entry's id, `satnum|name`: the web app's identity. A custom satellite's has a
    /// prefix of its own, so that it is an entry beside a group's of its name and
    /// number, with its own window, passes and place on the globe (ADR 0014).
    public static func id(of record: GPRecord) -> String {
        record.isCustom ? "\(CustomSatellites.idPrefix)\(record.satnum)|\(record.name)" : "\(record.satnum)|\(record.name)"
    }

    /// The catalog number an id was made from.
    static func satnum(of id: String) -> Substring {
        id.prefix { $0 != "|" }
    }

    /// The entry for this id, or the one under the same catalog number that
    /// replaced it, as a renamed satellite keeps: CelesTrak names a new launch
    /// "OBJECT A" until it knows.
    public func entry(orSuccessorOf id: String) -> CatalogEntry? {
        entries(orSuccessorsOf: [id])[id]
    }

    /// `entry(orSuccessorOf:)` for many ids, walking the catalog once at most. Where
    /// two entries share the catalog number, the newest element set's is the
    /// successor, then the lesser id. A custom satellite has none, and is none.
    public func entries(orSuccessorsOf ids: some Sequence<String>) -> [String: CatalogEntry] {
        var found: [String: CatalogEntry] = [:]
        var lost: [Substring: [String]] = [:]
        for id in ids {
            if let entry = entries[id] {
                found[id] = entry
            } else if !id.hasPrefix(CustomSatellites.idPrefix) {
                lost[Self.satnum(of: id), default: []].append(id)
            }
        }
        guard !lost.isEmpty else {
            return found
        }
        var successors: [Substring: CatalogEntry] = [:]
        for entry in entries.values {
            let satnum = Self.satnum(of: entry.id)
            guard lost[satnum] != nil else {
                continue
            }
            if let kept = successors[satnum] {
                let epochs = (entry.record.meanElements.epoch.julianDate, kept.record.meanElements.epoch.julianDate)
                guard epochs.0 > epochs.1 || (epochs.0 == epochs.1 && entry.id < kept.id) else {
                    continue
                }
            }
            successors[satnum] = entry
        }
        for (satnum, ids) in lost {
            for id in ids {
                found[id] = successors[satnum]
            }
        }
        return found
    }

    /// The tags each group was last added with, which its entries carry.
    private var groupTags: [String: Set<String>] = [:]
    /// The ids each group served when last added: the entries whose `groups` hold it.
    private var members: [String: Set<String>] = [:]

    /// Whether the group with this name has been added.
    public func hasGroup(_ name: String) -> Bool {
        groupTags[name] != nil
    }

    /// Adds a group's records, or newer element sets for satellites already known:
    /// two groups serving one satellite may lag each other, and the newer epoch
    /// wins. A group's records are the whole group: a satellite it no longer
    /// serves, renamed or decayed since a copy kept on disk or shipped in the
    /// app, leaves the group, and the catalog once no group serves it. Whether
    /// anything changed.
    @discardableResult
    public mutating func add(_ records: [GPRecord], tags: [String], group: String) -> Bool {
        var changed = false
        var arrived = false
        // One copy each, which the group's new entries share.
        let tagSet = Set(tags)
        let groups: Set = [group]
        groupTags[group] = tagSet
        var served = Set<String>(minimumCapacity: records.count)
        for record in records {
            let id = Self.id(of: record)
            served.insert(id)
            guard var entry = entries[id] else {
                entries[id] = CatalogEntry(id: id, record: record, tags: tagSet, groups: groups)
                changed = true
                arrived = true
                continue
            }
            var modified = entry.groups.insert(group).inserted
            // Assigned only when they differ, else a newer element set stored below
            // would carry a copy of its own.
            let tags = entry.groups == groups ? tagSet : self.tags(of: entry.groups)
            if tags != entry.tags {
                entry.tags = tags
                modified = true
            }
            if record != entry.record, record.meanElements.epoch.julianDate >= entry.record.meanElements.epoch.julianDate {
                entry.record = record
                modified = true
            }
            if modified {
                entries[id] = entry
                changed = true
            }
        }
        // What it served last time and no longer does: walking every entry for each
        // group took most of re-adding 18 unchanged groups, 124 ms on an M4 Pro.
        for id in members[group, default: []] where !served.contains(id) {
            guard var entry = entries[id], entry.groups.remove(group) != nil else {
                continue
            }
            if entry.groups.isEmpty {
                entries[id] = nil
                arrived = true
            } else {
                entry.tags = self.tags(of: entry.groups)
                entries[id] = entry
            }
            changed = true
        }
        if arrived {
            sortByName()
        } else if changed {
            byName = byName.map { entries[$0.id]! }
        }
        members[group] = served
        return changed
    }

    /// The custom satellites, in place of those set before: entries under the
    /// `Custom` tag that no group serves. Whether anything changed.
    @discardableResult
    public mutating func setCustom(_ satellites: [CustomSatellite]) -> Bool {
        var next: [String: CatalogEntry] = [:]
        for satellite in satellites {
            let id = Self.id(of: satellite.record)
            next[id] = CatalogEntry(id: id, record: satellite.record, tags: [CustomSatellites.tag])
        }
        let gone = entries.keys.filter { $0.hasPrefix(CustomSatellites.idPrefix) && next[$0] == nil }
        let changed = next.filter { entries[$0.key] != $0.value }
        guard !gone.isEmpty || !changed.isEmpty else {
            return false
        }
        for id in gone {
            entries[id] = nil
        }
        entries.merge(changed) { $1 }
        sortByName()
        return true
    }

    private mutating func sortByName() {
        let values = Array(entries.values)
        byName = values.indices.sorted { values[$0].name != values[$1].name ? values[$0].name < values[$1].name : values[$0].id < values[$1].id }
            .map { values[$0] }
    }

    /// The entries that pass `isIncluded`, by name.
    public func entriesByName(where isIncluded: (CatalogEntry) -> Bool) -> [CatalogEntry] {
        byName.filter(isIncluded)
    }

    /// What the groups serving an entry tag it with.
    private func tags(of groups: Set<String>) -> Set<String> {
        groups.reduce(into: Set<String>()) { $0.formUnion(groupTags[$1] ?? []) }
    }

    public func entries(tagged tag: String) -> [CatalogEntry] {
        entriesByName { $0.tags.contains(tag) }
    }

    /// What the browser's search box finds, as the web app's: of `tags`, those that
    /// hold the query, then the satellites whose "NAME SATNUM" does, ignoring case, so
    /// "2554" finds 25544. One satellite a name, as a name is what switches one on.
    /// None that only `searchOnly` tags carry when another entry of its catalog
    /// number has a group row: a group can rename a satellite a search-only group
    /// also serves, which the catalog then holds under both names.
    public func search(_ query: String, tags: [String] = [], searchOnly: Set<String> = []) -> CatalogMatches {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !needle.isEmpty else {
            return CatalogMatches()
        }
        // Without a space the needle lies wholly in the name or in the number.
        let spans = needle.contains(" ")
        var found = entriesByName { entry in
            spans ? "\(entry.name.uppercased()) \(entry.satnum)".contains(needle) : entry.name.uppercased().contains(needle) || entry.satnum.contains(needle)
        }
        let isSearchOnly = { (entry: CatalogEntry) in !entry.tags.isEmpty && entry.tags.isSubset(of: searchOnly) }
        let searchOnlySatnums = Set(found.lazy.filter(isSearchOnly).map(\.satnum))
        if !searchOnlySatnums.isEmpty {
            let pickable = Set(entries.values.lazy.filter { searchOnlySatnums.contains($0.satnum) && !isSearchOnly($0) }.map(\.satnum))
            found.removeAll { isSearchOnly($0) && pickable.contains($0.satnum) }
        }
        // A name once, a custom satellite's before a group's, as the web app's
        // catalog takes custom satellites in first.
        let customNames = Set(found.lazy.filter(\.record.isCustom).map(\.name))
        found.removeAll { !$0.record.isCustom && customNames.contains($0.name) }
        var names = Set<String>()
        found.removeAll { !names.insert($0.name).inserted }
        return CatalogMatches(tags: tags.filter { $0.uppercased().contains(needle) }, entries: found)
    }
}

/// What the browser's search finds (`Catalog.search`), the groups before the
/// satellites, as the web app lists them.
public struct CatalogMatches: Sendable, Equatable {
    /// The tags that hold the query, in the order they were given.
    public var tags: [String]
    /// The satellites, by name.
    public var entries: [CatalogEntry]

    public init(tags: [String] = [], entries: [CatalogEntry] = []) {
        self.tags = tags
        self.entries = entries
    }

    public var isEmpty: Bool { tags.isEmpty && entries.isEmpty }
}

/// Which catalog entries are live satellites (CONTEXT.md, Activation): those an
/// enabled tag carries and that were not opted out one by one, plus those enabled
/// by name, plus the tracked one. The three lists only mean something together,
/// so they change together.
public struct Activation: Sendable, Equatable {
    public private(set) var enabledTags: Set<String>
    public private(set) var enabledSatellites: Set<String>
    public private(set) var disabledSatellites: Set<String>

    public init(enabledTags: Set<String> = [], enabledSatellites: Set<String> = [], disabledSatellites: Set<String> = []) {
        self.enabledTags = enabledTags
        self.enabledSatellites = enabledSatellites
        self.disabledSatellites = disabledSatellites.subtracting(enabledSatellites)
    }

    public func isActive(_ entry: CatalogEntry, tracked: String? = nil) -> Bool {
        let byTag = !entry.tags.isDisjoint(with: enabledTags) && !disabledSatellites.contains(entry.name)
        return byTag || enabledSatellites.contains(entry.name) || entry.name == tracked
    }

    /// How many entries carry each tag, and how many of those are active: what the
    /// tag rows show, without sorting or copying their members. In one walk of the
    /// catalog: a walk a tag, a row each, took 100 ms for 18 groups on an M4 Pro.
    public func tagCounts(in catalog: Catalog) -> [String: (active: Int, total: Int)] {
        var counts: [String: (active: Int, total: Int)] = [:]
        for entry in catalog.entries.values {
            let active = isActive(entry) ? 1 : 0
            for tag in entry.tags {
                // One lookup a tag, through the subscript's modify.
                count(&counts[tag, default: (0, 0)], active: active)
            }
        }
        return counts
    }

    private func count(_ counts: inout (active: Int, total: Int), active: Int) {
        counts = (counts.active + active, counts.total + 1)
    }

    public func active(in catalog: Catalog, tracked: String? = nil) -> [CatalogEntry] {
        catalog.entriesByName { isActive($0, tracked: tracked) }
    }

    /// A whole group on or off. Turning it on takes back every opt-out inside it;
    /// turning it off drops what was enabled one by one inside it, so that off
    /// means off.
    public mutating func setTag(_ tag: String, enabled: Bool, members: [CatalogEntry]) {
        let names = Set(members.map(\.name))
        if enabled {
            enabledTags.insert(tag)
            disabledSatellites.subtract(names)
        } else {
            enabledTags.remove(tag)
            enabledSatellites.subtract(names)
        }
    }

    /// One satellite on or off, whatever enabled it.
    public mutating func setSatellite(_ entry: CatalogEntry, enabled: Bool) {
        if enabled {
            enabledSatellites.insert(entry.name)
            disabledSatellites.remove(entry.name)
        } else {
            enabledSatellites.remove(entry.name)
            if !entry.tags.isDisjoint(with: enabledTags) {
                disabledSatellites.insert(entry.name)
            }
        }
    }

    /// Satellites on by name, whatever their tags, as a link names them.
    public mutating func enable(named names: some Sequence<String>) {
        let names = Set(names)
        enabledSatellites.formUnion(names)
        disabledSatellites.subtract(names)
    }

    /// Drops a name from both lists, for a satellite no longer in the catalog.
    public mutating func forget(_ name: String) {
        enabledSatellites.remove(name)
        disabledSatellites.remove(name)
    }

    public mutating func clear() {
        self = Activation()
    }
}

extension Sequence<String> {
    /// A to Z as the web app's `localeCompare` sorts the satellite groups, held to it
    /// by the parity fixtures.
    public func alphabetical() -> [String] {
        sorted { $0.localizedCompare($1) == .orderedAscending }
    }
}
