import Foundation
import Observation
import SatvisCore
import SatvisData

/// What can be shown and what is: the preset's groups, the catalog of what has
/// loaded, the activation over it, the components drawn, and the tracked
/// satellite. Groups load when something needs them, as on the web: from the
/// kept copy at once, then from the worker (`GroupLoader`).
@Observable
final class CatalogModel {
    struct Group: Identifiable, Hashable {
        var name: String
        var tags: [String]
        var searchOnly: Bool
        /// From the group index, for a group not loaded yet.
        var count: Int
        var id: String { name }
    }

    /// The group index as last loaded.
    private(set) var index: GroupIndex?
    private(set) var groups: [Group] = []
    /// The preset the catalog is on, nil for the default one.
    private(set) var presetName: String?
    private(set) var catalog = Catalog()
    private(set) var activation = Activation()
    private(set) var components: SatelliteComponents = [.point, .label]
    /// What is past its budget for what is active.
    private var budgets = ComponentBudgets()
    /// What the link being opened names in `elements`: kept through the crossing
    /// its own activation causes.
    @ObservationIgnored private var named: SatelliteComponents = []
    /// Counts what `show` was given, for a load that ends once something else is shown.
    @ObservationIgnored private var shows = 0
    /// The tracked satellite, by catalog id: the session's `Focus.trackedSatellite`,
    /// which stays active.
    private(set) var tracked: String?
    /// The satellites drawn, by name. Kept rather than worked out on every read:
    /// the catalog can hold tens of thousands.
    private(set) var activeEntries: [CatalogEntry] = []
    @ObservationIgnored private let loader: GroupLoader
    /// The custom satellites, kept on the device (ADR 0014).
    private(set) var customSatellites: [CustomSatellite] = []
    @ObservationIgnored private let customStorage: CustomSatelliteStorage
    /// Reads and keeps in turn, off the main thread: a pasted catalog runs to megabytes.
    @ObservationIgnored private let customFile = DispatchQueue(label: "org.frcy.app.satvis.customSatellites", qos: .utility)
    /// Clear all or a new link supersedes edits still waiting for a group.
    @ObservationIgnored private var pendingTags: [String: UUID] = [:]
    /// Every tag's counts, worked out at the first read after the catalog or the
    /// activation changes: each tag row reads its own on every redraw.
    @ObservationIgnored private var tagCounts: [String: (active: Int, total: Int)]?

    init(loader: GroupLoader, customStorage: CustomSatelliteStorage) {
        self.loader = loader
        self.customStorage = customStorage
    }

    /// Reads the kept custom satellites in, under any added meanwhile of the same name.
    func loadCustom() async {
        let storage = customStorage
        let kept = await withCheckedContinuation { continuation in
            customFile.async { continuation.resume(returning: storage.satellites()) }
        }
        guard !kept.isEmpty else {
            return
        }
        if customSatellites.isEmpty {
            customSatellites = kept
            catalog.setCustom(kept)
        } else {
            let added = Set(customSatellites.map(\.record.name))
            setCustom(kept.filter { !added.contains($0.record.name) } + customSatellites)
        }
        changed()
    }

    /// The components past their budget for what is active, which links leave
    /// out of the default for `elements`, so that one naming them keeps them.
    var overBudget: SatelliteComponents { budgets.over }

    /// The preset's defaults, in the url's vocabulary.
    var presetDefaults: [String: String] {
        index?.presetDefaults(named: presetName) ?? [:]
    }

    /// The index to start on, waiting for one while there is none
    /// (`GroupLoader.firstIndex`).
    func loadIndex(waiting: @Sendable () async -> Void) async {
        guard index == nil else {
            return
        }
        if let first = await loader.firstIndex(waiting: waiting) {
            index = first
        }
    }

    /// Asks the worker for the index again, keeping the last when it cannot be asked.
    func refreshIndex() async {
        if let fresh = await loader.refreshIndex() {
            index = fresh
        }
    }

    /// Takes a preset's groups, with what is active and drawn over them, and loads
    /// the groups that needs: the enabled tags', or every one where satellites are
    /// named, since a name does not say which group it is in.
    /// `named` is what the link names in `elements`, which a budget crossed on
    /// the way does not switch off.
    func open(preset: String?, activation: Activation, components: SatelliteComponents, named: SatelliteComponents = []) async {
        show(preset: preset, activation: activation, components: components, named: named)
        await loadShown()
    }

    /// What `open` shows before it loads.
    func show(preset: String?, activation: Activation, components: SatelliteComponents, named: SatelliteComponents = []) {
        pendingTags.removeAll()
        presetName = preset
        if let index {
            apply(index)
        }
        self.activation = activation
        self.components = components
        self.named = named
        shows += 1
        // Counted afresh for what this link activates.
        budgets = ComponentBudgets()
        changed()
    }

    /// The rest of `open`: loads the groups what is shown needs.
    func loadShown() async {
        let shown = shows
        await load(shownGroups)
        // Another link's by now, whose own load ends it.
        if shown == shows {
            named = []
        }
    }

    /// Whether every group that what is shown needs has come: a load ends without those
    /// the worker did not answer for. Satellites shown by name alone need no more than
    /// themselves.
    var hasLoadedShown: Bool {
        activation.enabledTags.isEmpty && activation.enabledSatellites.allSatisfy { loadedEntry(named: $0) != nil }
            || shownGroups.allSatisfy { catalog.hasGroup($0.name) }
    }

    /// The enabled tags' groups, or every one where satellites are named.
    private var shownGroups: [Group] {
        // A custom satellite's name is known to be no group's.
        let custom = Set(customSatellites.map(\.record.name))
        if !activation.enabledSatellites.union(activation.disabledSatellites).isSubset(of: custom) {
            return groups
        }
        return groups.filter { !$0.tags.isEmpty && !Set($0.tags).isDisjoint(with: activation.enabledTags) }
    }

    /// A satellite by name, among the groups loaded, loading every one first.
    func entry(named name: String) async -> CatalogEntry? {
        if let entry = loadedEntry(named: name) {
            return entry
        }
        await load(groups)
        return loadedEntry(named: name)
    }

    /// A satellite by name, among the groups loaded: a custom one first, as on the web.
    func loadedEntry(named name: String) -> CatalogEntry? {
        let named = catalog.entries.values.filter { $0.name == name }
        return named.first { $0.record.isCustom } ?? named.first
    }

    /// Asks the worker for the index again and takes it up and, `refetching`, asks
    /// about every group loaded so far, which costs a 304 for each that has not
    /// changed. For a return to the foreground: a suspended app can sit on old
    /// element sets for days.
    func revalidate(refetching: Bool = true) async {
        await refreshIndex()
        if let index {
            apply(index)
        }
        guard refetching else {
            return
        }
        await loader.revalidate(groups.map(\.name), deliver: deliver(to: groups))
    }

    /// Every tag a browsable group carries, and `Custom` while there are custom satellites,
    /// A to Z as the web app's `localeCompare` lists them.
    var tags: [String] {
        var seen = Set<String>()
        let custom = customSatellites.isEmpty ? [] : [CustomSatellites.tag]
        return (groups.filter { !$0.searchOnly }.flatMap(\.tags) + custom).filter { seen.insert($0).inserted }.alphabetical()
    }

    /// Satellites carrying a tag, loading its groups first.
    func entries(tagged tag: String) async -> [CatalogEntry] {
        await load(groups.filter { $0.tags.contains(tag) })
        return catalog.entries(tagged: tag)
    }

    /// An estimate until its groups load: the index's counts.
    func counts(tagged tag: String) -> (active: Int, total: Int) {
        // Read every time, so a row is still redrawn when either changes.
        let (catalog, activation) = (catalog, activation)
        if tagCounts == nil {
            tagCounts = activation.tagCounts(in: catalog)
        }
        let counts = tagCounts?[tag] ?? (0, 0)
        guard counts.total == 0 else { return counts }
        return (0, groups.filter { $0.tags.contains(tag) }.map(\.count).reduce(0, +))
    }

    /// Tags only search-only groups carry, which have no group row (CONTEXT.md, Search-only).
    var searchOnlyTags: Set<String> {
        Set(groups.filter(\.searchOnly).flatMap(\.tags)).subtracting(tags)
    }

    /// Searching looks through everything, so it loads everything.
    func search(_ query: String) async -> CatalogMatches {
        await loadAll()
        let (catalog, tags, searchOnly) = (catalog, tags, searchOnlyTags)
        return await Task.detached(priority: .userInitiated) {
            catalog.search(query, tags: tags, searchOnly: searchOnly)
        }.value
    }

    /// Every group of the preset, for a search about to start.
    func loadAll() async {
        await load(groups)
    }

    /// Whether every group of the index is in the catalog.
    var isAllLoaded: Bool {
        groups.allSatisfy { catalog.hasGroup($0.name) }
    }

    func setTag(_ tag: String, enabled: Bool) async {
        let request = UUID()
        pendingTags[tag] = request
        let members = await entries(tagged: tag)
        guard pendingTags[tag] == request else { return }
        pendingTags[tag] = nil
        activation.setTag(tag, enabled: enabled, members: members)
        changed()
    }

    func setSatellite(_ entry: CatalogEntry, enabled: Bool) {
        activation.setSatellite(entry, enabled: enabled)
        changed()
    }

    /// Turns the satellite on, never off: opening its info panel needs it built. The web
    /// app's `activateSatellite`.
    func activate(_ entry: CatalogEntry) {
        if !activation.isActive(entry) {
            setSatellite(entry, enabled: true)
        }
    }

    /// Adds custom satellites over kept ones of their names, and shows the first `showCap`.
    func addCustom(_ added: [CustomSatellite]) {
        let names = Set(added.map(\.record.name))
        setCustom(customSatellites.filter { !names.contains($0.record.name) } + added)
        activation.enable(named: added.prefix(CustomSatellites.showCap).map(\.record.name))
        changed()
    }

    /// Drops the custom satellite `name` from the catalog and the activation, the last with
    /// its tag. Followed or open, it is let go by `Focus.catalogChanged`.
    func removeCustom(named name: String) {
        setCustom(customSatellites.filter { $0.record.name != name })
        activation.forget(name)
        if customSatellites.isEmpty {
            activation.setTag(CustomSatellites.tag, enabled: false, members: [])
        }
        changed()
    }

    private func setCustom(_ satellites: [CustomSatellite]) {
        customSatellites = satellites
        catalog.setCustom(satellites)
        let storage = customStorage
        customFile.async { storage.keep(satellites) }
    }

    func clearAll() {
        pendingTags.removeAll()
        activation.clear()
        changed()
    }

    func setComponent(_ component: SatelliteComponents, enabled: Bool) {
        if enabled {
            components.insert(component)
        } else {
            components.remove(component)
        }
    }

    func setTracked(_ id: String?) {
        tracked = id
        changed()
    }

    /// The preset's groups, as the index now describes them.
    private func apply(_ index: GroupIndex) {
        guard let preset = index.preset(named: presetName) else {
            return
        }
        let statuses = Dictionary(index.groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let next = preset.groups.compactMap { entry in
            statuses[entry.name].map { Group(name: entry.name, tags: $0.tags, searchOnly: entry.searchOnly, count: $0.count) }
        }
        if next != groups {
            groups = next
        }
    }

    /// Loads the groups not loaded yet. Returns once each is in the catalog, from
    /// the kept copy where there is one; the worker's answer follows by itself.
    private func load(_ wanted: [Group]) async {
        await loader.load(wanted.map(\.name), deliver: deliver(to: wanted))
    }

    /// Takes the records of any of `groups` into the catalog, with its tags as
    /// they were asked for.
    private func deliver(to groups: [Group]) -> GroupLoader.Deliver {
        let byName = Dictionary(groups.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return { name, records in
            if let group = byName[name] {
                await self.add(records, to: group)
            }
        }
    }

    private func add(_ records: [GPRecord], to group: Group) {
        if catalog.add(records, tags: group.tags, group: group.name) {
            changed()
        }
    }

    /// Works out what is drawn again.
    private func changed() {
        tagCounts = nil
        let active = activation.active(in: catalog, tracked: tracked.flatMap { catalog.entries[$0]?.name })
        if active != activeEntries {
            activeEntries = active
        }
        let modelled = active.count { $0.record.model != nil }
        var budgets = budgets
        let next = budgets.components(components, active: active.count, modelled: modelled, named: named)
        if budgets != self.budgets {
            self.budgets = budgets
        }
        if next != components {
            components = next
        }
    }
}
