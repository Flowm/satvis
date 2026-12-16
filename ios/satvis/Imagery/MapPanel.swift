import SatvisCore
import SatvisRender
import SwiftUI

/// What the globe is covered with and drawn against: the web app's Map panel,
/// less the overlays, surfaces and Tycho star map the app does not draw, with every
/// satellite's imagery under its own heading (ADR 0021).
struct MapPanel: View {
    @Bindable var session: Session
    /// Opens a satellite's info panel, which its imagery button has turned on.
    let onShow: (CatalogEntry) -> Void

    var body: some View {
        PanelSection("Basemap") {
            Choices(selection: $session.baseLayer, options: BaseLayer.allCases.map { ($0.title, $0) })
        }
        SatelliteImagerySection(catalog: session.catalog, imagery: session.instrumentImagery, clock: session.clock, onShow: onShow)
        // The web app's names for the two.
        PanelSection("Terrain") {
            Segments(title: "Terrain", selection: $session.terrain, options: [("None", false), ("Re:Earth", true)])
        }
        // Ticks Deep Star (1K) for the Tycho map a link may name, which it draws.
        PanelSection("Star map") {
            Choices(
                selection: Binding {
                    session.starMap.drawn
                } set: {
                    session.starMap = $0
                },
                options: StarMapName.drawable.map { ($0.title, $0) })
        }
    }
}

/// The Map panel's satellite imagery, the web app's MapImageryLayers (ADR 0021, 0024): the
/// layers the loaded records carry that have not stopped, in groups by orbit, one group
/// open at a time. The list is read off the records, so the panel's first showing loads
/// every group, as the satellite browser does.
private struct SatelliteImagerySection: View {
    let catalog: CatalogModel
    let imagery: InstrumentImagery
    let clock: ViewerClock
    let onShow: (CatalogEntry) -> Void
    /// Whether `loadAll` has returned, loaded or not.
    @State private var loaded = false
    /// The info panel's tab, the Imagery tab once a row's button is pressed.
    @AppStorage("infoPanelTab") private var tab = InfoTab.orbit

    var body: some View {
        // Worked out here, where only the catalog is read, so that a switch flipped in the
        // list does not go through every record again.
        SatelliteImageryList(
            listings: SatelliteDetails.imageryListings(catalog.catalog.entries.values.map(\.record)), imagery: imagery, clock: clock,
            isLoading: !loaded && !catalog.isAllLoaded, onShow: show
        )
        .task {
            await catalog.loadAll()
            loaded = true
        }
    }

    /// Opens the satellite's info panel at its Imagery tab, turning it on if need be, as
    /// the satellite browser does.
    private func show(_ satellite: SatelliteDetails.ImageryListing.Satellite) {
        guard let entry = catalog.catalog.entry(orSuccessorOf: satellite.id) else {
            return
        }
        catalog.activate(entry)
        tab = .imagery
        onShow(entry)
    }
}

/// The satellite imagery's groups, rows and buttons.
private struct SatelliteImageryList: View {
    let listings: [Listing]
    let imagery: InstrumentImagery
    let clock: ViewerClock
    let isLoading: Bool
    let onShow: (Listing.Satellite) -> Void
    /// The group the user opened, or `.some(nil)` for none; nil until they choose, when
    /// the first group with a layer on is open.
    @State private var chosen: Listing.Group??
    /// The newest pass of each passes layer of the open group, by token.
    @State private var latest = LatestPasses()
    @ScaledMetric(relativeTo: .body) private var iconSide = 20.0

    typealias Listing = SatelliteDetails.ImageryListing

    var body: some View {
        // The groups wait for every group, so that no header or row moves as the rest arrive.
        let listings = isLoading ? [] : listings
        let listed = Set(listings.map(\.token))
        let groups = Listing.Group.allCases.compactMap { key -> (key: Listing.Group, rows: [SatelliteDetails.ImageryRow], shown: Int)? in
            let layers = listings.filter { $0.group == key }
            return layers.isEmpty ? nil : (key, SatelliteDetails.imageryRows(layers), layers.filter { imagery.isShown($0.token) }.count)
        }
        let open = chosen ?? groups.first { $0.shown > 0 }?.key
        // A composite's is no one satellite's own.
        let passes = (groups.first { $0.key == open }?.rows ?? []).flatMap { row in
            row.cells.compactMap { cell -> (key: String, layer: SatelliteDetails.GranuleLayer)? in
                guard cell.listing.type == .passes, case .satellite = cell.listing.kind, let layer = cell.listing.imagery.granuleLayer else {
                    return nil
                }
                return (cell.listing.token, layer)
            }
        }
        // Before the list arrives, or while its record has not loaded, so that a layer on
        // the globe can still be taken off.
        let unlisted = imagery.tokens.filter { !listed.contains($0) }
        PanelSection("Satellite imagery") {
            if !unlisted.isEmpty {
                PanelCard {
                    ForEach(unlisted, id: \.self) { token in
                        // By its layer's id while no loaded record carries it.
                        Toggle(imagery.labels[token] ?? String(token.drop { $0 != ":" }.dropFirst()), isOn: shown(token, open: open))
                    }
                }
            }
            if groups.isEmpty {
                Text(isLoading ? "Loading the imagery list…" : "No satellite has imagery.")
                    .font(.panelNote)
                    .foregroundStyle(.secondary)
            } else {
                PanelCard {
                    ForEach(groups, id: \.key) { group in
                        Button {
                            chosen = .some(open == group.key ? nil : group.key)
                        } label: {
                            PanelRow {
                                Image(Self.icon(group.key))
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: iconSide, height: iconSide)
                            } title: {
                                HStack(spacing: 6) {
                                    Text(Self.title(group.key))
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                    // The web app's count badge while a layer is on.
                                    Text(group.shown > 0 ? "\(group.shown) on" : "\(group.rows.count)")
                                        .font(.panelNote.weight(group.shown > 0 ? .semibold : .regular))
                                        .foregroundStyle(group.shown > 0 ? .primary : .secondary)
                                        .monospacedDigit()
                                        .padding(.horizontal, group.shown > 0 ? 7 : 0)
                                        .padding(.vertical, 1)
                                        .background(group.shown > 0 ? Color.panelSelected : .clear, in: .capsule)
                                        .fixedSize()
                                    Image(systemName: open == group.key ? "chevron.up" : "chevron.down")
                                        .font(.panelCaption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .fixedSize()
                                }
                            }
                        }
                        .buttonStyle(PanelRowStyle())
                        .accessibilityLabel(Self.title(group.key))
                        .accessibilityValue(group.shown > 0 ? "\(group.shown) on" : group.rows.count == 1 ? "1 satellite" : "\(group.rows.count) satellites")
                        .accessibilityHint(open == group.key ? "Hides its layers" : "Shows its layers")
                        if open == group.key {
                            ForEach(group.rows) { row in
                                self.row(row, open: open)
                            }
                        }
                    }
                }
            }
        }
        .task(id: passes.map(\.key)) {
            await latest.follow(passes)
        }
    }

    /// A satellite or composite, "METEOSAT-12", not "METEOSAT-12 (MTG-I1)", and a button a
    /// layer; a satellite's second layer of a type only while it is on.
    private func row(_ row: SatelliteDetails.ImageryRow, open: Listing.Group?) -> some View {
        let isOn = row.cells.contains { imagery.isShown($0.listing.token) }
        let buttons = HStack(spacing: 6) {
            ForEach(row.cells.filter { !$0.extra || imagery.isShown($0.listing.token) }, id: \.listing.key) { cell in
                typeButton(row, cell, open: open)
            }
        }
        .fixedSize()
        return VStack(alignment: .leading, spacing: 4) {
            // The buttons right-aligned beside the name, as the web app's, or under it
            // where they do not fit, still right-aligned.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name(row).fixedSize()
                    Spacer(minLength: 0)
                    buttons
                }
                VStack(alignment: .trailing, spacing: 4) {
                    name(row).frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
            }
            .foregroundStyle(isOn ? .primary : .secondary)
            ForEach(row.cells.filter { $0.listing.type == .passes && imagery.isShown($0.listing.token) }, id: \.listing.key) { cell in
                PassNotice(latest: latest, key: cell.listing.token, clock: clock)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: PanelMetrics.row, alignment: .leading)
        // A row with a layer on raised, as the web app's.
        .background(isOn ? Color.panelRaisedHover : .clear)
    }

    /// The row's name: a satellite's opens its Imagery tab, a composite's a menu of its satellites.
    @ViewBuilder private func name(_ row: SatelliteDetails.ImageryRow) -> some View {
        if row.isComposite {
            let satellites = Dictionary(
                row.cells.flatMap { cell -> [Listing.Satellite] in if case .composite(let satellites) = cell.listing.kind { satellites } else { [] } }.map { ($0.id, $0) }
            ) { first, _ in first }.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            Menu {
                Section("Show the imagery of") {
                    ForEach(satellites, id: \.id) { satellite in
                        Button(satellite.name, systemImage: "satellite") {
                            onShow(satellite)
                        }
                    }
                }
            } label: {
                Text(row.name).frame(minHeight: 28)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Show the imagery of a satellite of the \(row.name.lowercased())")
            .tooltip("Show the imagery of one of its satellites")
        } else if case .satellite(let satellite, _) = row.cells.first?.listing.kind {
            Button {
                onShow(satellite)
            } label: {
                Text(row.name.replacing(/\s*\(.*\)$/, with: "")).frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show the imagery of \(row.name)")
            .tooltip("Show the imagery of \(row.name)")
        }
    }

    /// A row's button for one layer, named by its type, which shows or hides it.
    private func typeButton(_ row: SatelliteDetails.ImageryRow, _ cell: SatelliteDetails.ImageryRow.Cell, open: Listing.Group?) -> some View {
        let layer = cell.listing
        let isShown = imagery.isShown(layer.token)
        // Every minute, for the newest pass's age in the tooltip, as ADR 0024 has it said again.
        return TimelineView(.everyMinute) { _ in
            Button {
                shown(layer.token, open: open).wrappedValue = !isShown
            } label: {
                Label {
                    Text(cell.name)
                } icon: {
                    Image(layer.type.image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: iconSide * 0.7, height: iconSide * 0.7)
                }
                .labelStyle(TypeButtonLabelStyle())
                .font(.panelCaption)
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
                .foregroundStyle(isShown ? Color.panelInk : .secondary)
                .background(isShown ? Color.panelAccent.opacity(0.22) : .clear, in: .capsule)
                .overlay {
                    Capsule().strokeBorder(isShown ? Color.panelAccent : Color.white.opacity(0.12))
                }
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isComposite ? "\(row.name), \(cell.name)" : "\(layer.type.title) of \(row.name)\(cell.extra ? " \(cell.name)" : "")")
            .accessibilityValue(isShown ? "On" : "Off")
            .accessibilityAddTraits(isShown ? [.isSelected] : [])
            .accessibilityHint(tooltip(layer))
            .help(tooltip(layer))
        }
    }

    /// What the layer is, as its card says it, and for passes how old the newest is, once known.
    private func tooltip(_ layer: Listing) -> String {
        let newest = layer.type == .passes ? latest.latest[layer.token]?.pictured.start : nil
        return [
            layer.type.title, layer.words.picture, layer.words.cropped, layer.words.updates,
            newest.map { "Newest pass \(Formats.timeAgo($0, now: Date.now.timeIntervalSince1970 * 1000))" },
        ].compactMap(\.self).joined(separator: "\n")
    }

    /// Whether the layer `token` names is on the globe, and a switch's way to set it,
    /// which keeps `open` open: else taking off a group's last layer closed the group
    /// under the finger.
    private func shown(_ token: String, open: Listing.Group?) -> Binding<Bool> {
        Binding {
            imagery.isShown(token)
        } set: {
            chosen = chosen ?? .some(open)
            imagery.show(token, $0)
        }
    }

    /// A group's row, as the web app names it.
    private static func title(_ group: Listing.Group) -> LocalizedStringKey {
        switch group {
        case .geo: "GEO satellites"
        case .leo: "LEO satellites"
        }
    }

    /// A group's mark, the web app's.
    private static func icon(_ group: Listing.Group) -> ImageResource {
        switch group {
        case .geo: .lucideEarth
        case .leo: .lucideOrbit
        }
    }
}

extension SatelliteDetails.ImageryType {
    /// Its icon, the web app's (`IMAGERY_TYPES`, src/config/instrumentImagery.ts).
    var image: ImageResource {
        switch self {
        case .passes: .lucideRoute
        case .daily: .lucideCalendarDays
        case .orbits: .lucideLayers
        case .live: .lucideEarth
        case .mosaic: .lucideGlobe
        case .scenes: .lucideImages
        }
    }
}

/// A type button's icon close beside its name.
private struct TypeButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
