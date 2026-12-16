import SatvisCore
import SatvisRender
import SwiftUI

/// What the web app's EntityInfoPanel shows for a satellite: who it is, then its
/// orbit, the spacecraft, its instruments, their imagery and its passes, a tab each.
struct InfoPanel: View {
    let entry: CatalogEntry
    let session: Session
    /// The tab chosen last, kept across selections and shared with the station panel, as on the web.
    @AppStorage("infoPanelTab") private var tab = InfoTab.orbit
    /// The instruments whose facts are unfolded.
    @State private var unfoldedInstruments: Set<String> = []
    /// The instrument whose imagery button opened the Imagery tab, scrolled to there.
    @State private var imageryFocus: String?
    /// The Imagery tab's pictures, a layer each, built as the satellite is selected:
    /// centred under it then, so that they do not reload as it moves.
    @State private var previews: [ImageryLayer: ImageryPreviewSource] = [:]
    /// The cards' width, the tab row's, in points.
    @State private var cardsWidth = 0.0
    /// The newest pass of each of the satellite's granule layers.
    @State private var latestPasses = LatestPasses()
    /// What its granule layers recorded over each station.
    @State private var recorded = RecordedOverpasses()
    /// Compact on a phone, where the subtitle has a line of its own under the bar's
    /// buttons: beside them it was cut to "#27424 · LEO (SSO)…".
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var subtitleApart: Bool { sizeClass == .compact }

    /// Why an old element set's notice matters, the web app's tooltip on it.
    private static let drift: LocalizedStringKey = "Only the latest element set is kept, so positions far from its epoch drift by kilometres to thousands of kilometres."

    private var propagator: SGP4Propagator? { try? SGP4Propagator(entry.record.meanElements) }

    var body: some View {
        let propagator = propagator
        let spacecraftFacts = SatelliteDetails.spacecraftFacts(entry.record)
        let links = WebTables.shared.externalLinks.compactMap { link in link.url(satnum: entry.satnum).map { (link, $0) } }
        // Only satellites a model manifest lists have one (ADR 0007).
        let modelFile = entry.record.model?.file
        // Only the few hundred satellites CEOS lists have any (ADR 0018).
        let instruments = SatelliteDetails.instruments(entry.record)
        let imagery = instruments.flatMap { instrument in instrument.imagery.map { ImageryLayer(instrument: instrument.name, imagery: $0) } }
        let hasSpacecraft = modelFile != nil || !spacecraftFacts.isEmpty || !links.isEmpty
        let tabs: [InfoTab] =
            [.orbit] + (hasSpacecraft ? [.spacecraft] : []) + (instruments.isEmpty ? [] : [.instruments]) + (imagery.isEmpty ? [] : [.imagery]) + [.passes]
        let shownTab = InfoTab.resolved(tab, among: tabs)
        NavigationStack {
            ScrollViewReader { scroller in
                List {
                    Group {
                        switch shownTab {
                        case .orbit:
                            orbit(propagator)
                        case .spacecraft:
                            spacecraft(modelFile: modelFile, facts: spacecraftFacts, links: links)
                        case .instruments:
                            instrumentList(instruments)
                        case .imagery:
                            ImageryCards(
                                layers: imagery, previews: previews, columns: ImageryCards.columns(width: cardsWidth), session: session, satellite: entry.id,
                                latest: latestPasses)
                        default:
                            PassesSections(
                                subject: .satellite(entry), clock: session.clock, passes: session.passes, recorded: recorded, replay: session.replay,
                                scroller: scroller)
                        }
                    }
                    .raisedRows()
                }
                // The Instruments tab's lines and header are shorter than a row of body text.
                .environment(\.defaultMinListRowHeight, 0)
                // A tab opens at its top, as the web app's, whose tab bodies are of their own.
                .id(shownTab)
                .tabBar {
                    if subtitleApart {
                        subheading(propagator)
                            .font(.panelNote)
                            .lineLimit(1)
                            .accessibilityHidden(true)
                            .padding(.bottom, 10)
                    }
                    // The web app's notice, amber as the deck's way back to rest.
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        if let propagator,
                            let notice = SatelliteDetails.staleElementsNotice(
                                epochMilliseconds: epochMilliseconds(julianDate: propagator.epochJulianDate), time: session.clock.now())
                        {
                            Label(notice, systemImage: "exclamationmark.triangle")
                                .font(.panelNote)
                                .foregroundStyle(Color.panelAmber)
                                .accessibilityHint(Self.drift)
                                .help(Self.drift)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 12)
                        }
                    }
                    TabPicker(tabs: tabs, tab: $tab, subject: .satellite(entry), clock: session.clock, passes: session.passes, imageryCount: imagery.count)
                        .onGeometryChange(for: Double.self) {
                            $0.size.width
                        } action: {
                            cardsWidth = $0
                        }
                }
                .onChange(of: imageryFocus) { reveal(imageryFocus, among: imagery, with: scroller) }
            }
            .panelList()
            .alertNotice(session.alerts)
            .task(id: entry.id) {
                await latestPasses.follow(imagery.compactMap { layer in layer.imagery.granuleLayer.map { (layer.imagery.key, $0) } })
            }
            .task(id: RecordedOverpasses.pairs(satellites: [entry], stations: session.passes.stations).map(\.key)) {
                await recorded.follow(RecordedOverpasses.pairs(satellites: [entry], stations: session.passes.stations))
            }
            // Synchronously, so that no frame shows the last satellite's state on this one.
            .onChange(of: entry.id, initial: true) {
                unfoldedInstruments = []
                let centre = try? propagator?.livePosition(epochMilliseconds: session.clock.now())
                previews = ImageryCards.previews(
                    imagery, centre: centre, halfWidthDeg: entry.record.orbitClass == .geo ? 72 : 32, now: Date.now.timeIntervalSince1970 * 1000)
            }
            #if os(macOS)
                .cardHeader {
                    title(propagator)
                } actions: {
                    AlertButton(subject: .satellite(entry.id), satellites: [entry], session: session)
                    ReplayLatestButton(session: session, recorded: recorded)
                    TrackButton(session: session, target: .satellite(entry.id))
                    Button("Close", systemImage: "xmark") { session.select(nil) }
                }
            #else
                .navigationTitle(entry.name)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    // Drawn here: a navigationSubtitle shows one line, and drops the chips' second.
                    ToolbarItem(placement: .title) {
                        title(propagator)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        AlertButton(subject: .satellite(entry.id), satellites: [entry], session: session)
                    }
                    // The spacer goes with Track, which the sky view lacks.
                    if session.observer == nil {
                        ToolbarSpacer(.fixed, placement: .primaryAction)
                        if recorded.latest != nil {
                            ToolbarItem(placement: .primaryAction) {
                                ReplayLatestButton(session: session, recorded: recorded)
                            }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            TrackButton(session: session, target: .satellite(entry.id))
                        }
                    }
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        Button("Close", systemImage: "xmark") { session.select(nil) }
                    }
                }
            #endif
        }
    }

    /// The name, over its catalog number and chips.
    private func title(_ propagator: SGP4Propagator?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.name)
                .font(.panelHeadline)
                // The buttons leave the title less room than the system title had.
                .minimumScaleFactor(0.8)
            if !subtitleApart {
                subheading(propagator)
            }
        }
        .font(.panelNote)
        .lineLimit(1)
        .leadingTitle()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(entry.name), catalog number \(entry.satnum), \(SatelliteDetails.chips(entry.record, propagator: propagator).joined(separator: ", "))"
        )
        // A menu rather than text selection, which would copy whichever of the two lines a press lands on.
        .contextMenu {
            Button("Copy Name", systemImage: "doc.on.doc") { Platform.copy(entry.name) }
            Button("Copy Catalog Number", systemImage: "number") { Platform.copy(entry.satnum) }
        }
    }

    /// Where it flies, where it is now, and the element set it is propagated from.
    @ViewBuilder private func orbit(_ propagator: SGP4Propagator?) -> some View {
        Section {
            ForEach(Array(SatelliteDetails.orbitFacts(entry.record, propagator: propagator).enumerated()), id: \.offset) { _, row in
                FactRow(label: row.0, value: row.1)
            }
        }
        PositionSection(satnum: entry.satnum, propagator: propagator, clock: session.clock)
        if let propagator {
            ElementSetSection(elements: SatelliteDetails.elements(entry.record, epochJulianDate: propagator.epochJulianDate))
        }
    }

    /// What it is, and where else to read about it.
    @ViewBuilder private func spacecraft(modelFile: String?, facts: [(String, String)], links: [(WebTables.Link, URL)]) -> some View {
        if let modelFile {
            Section {
                SatelliteModelView(modelFile: modelFile, name: entry.name, context: session.closeUpContext)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text(Platform.hasTouch ? "Drag to turn, pinch to zoom" : "Drag to turn, scroll to zoom")
            }
        }
        if !facts.isEmpty {
            Section {
                ForEach(Array(facts.enumerated()), id: \.offset) { _, row in
                    FactRow(label: row.0, value: row.1)
                }
            }
        }
        if !links.isEmpty {
            // One row, opening a menu of the sites: a row each, with its title, took a phone's sheet 320 pt.
            Section {
                Menu {
                    ForEach(links, id: \.0) { link, url in
                        Link(destination: url) {
                            Label(link.label, systemImage: "arrow.up.right")
                            Text(link.title)
                        }
                    }
                } label: {
                    HStack {
                        Text("Links")
                        Spacer(minLength: 8)
                        Text("\(links.count) sites")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.panelNote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                // A Menu paints its label in the tint, through the styles set inside it.
                .tint(.primary)
                .accessibilityLabel("Links")
                .accessibilityValue("\(links.count) sites")
            }
        }
    }

    /// What it observes with, and under it whose list it is.
    private func instrumentList(_ instruments: [SatelliteDetails.Instrument]) -> some View {
        Section {
            InstrumentList(
                instruments: instruments, unfolded: unfoldedInstruments,
                onToggle: { name in
                    withAnimation(.snappy) {
                        if unfoldedInstruments.remove(name) == nil {
                            unfoldedInstruments.insert(name)
                        }
                    }
                },
                onImagery: { name in
                    tab = .imagery
                    imageryFocus = name
                })
        } footer: {
            // CC BY 4.0 asks for the credit where the data is shown.
            Link(Credit.instruments.text, destination: Credit.instruments.link!)
                .font(.panelNote)
        }
    }

    /// The Imagery tab scrolled to `instrument`'s first card, once the tab has its cards,
    /// and the focus let go, so that the same button scrolls there again. At the top,
    /// where the web app scrolls the least that shows it: a picture fills most of a
    /// phone's sheet, and the least scroll left its link out of sight.
    private func reveal(_ instrument: String?, among layers: [ImageryLayer], with scroller: ScrollViewProxy) {
        guard let instrument, tab == .imagery else {
            return
        }
        // The rows the tab switch adds are laid out a pass after it.
        Task { @MainActor in
            withAnimation { scroller.scrollTo(ImageryCards.anchor(instrument, in: layers, columns: ImageryCards.columns(width: cardsWidth)), anchor: .top) }
            imageryFocus = nil
        }
    }

    /// The web app's subtitle line: the catalog number, then the chips, the orbit in
    /// its class's colour, the country, and a status other than Operational in amber.
    private func subheading(_ propagator: SGP4Propagator?) -> Text {
        let status = SatelliteDetails.status(entry.record)
        let chips = SatelliteDetails.chips(entry.record, propagator: propagator)
        return chips.enumerated().reduce(Text(verbatim: "#\(entry.satnum)").foregroundStyle(.secondary)) { line, item in
            let (index, chip) = item
            let color: Color = index == 0 ? Color(orbitClass: entry.record.orbitClass) : chip == status ? .panelAmber : .secondary
            return Text("\(line)\(Text(verbatim: " · ").foregroundStyle(.tertiary))\(Text(chip).foregroundStyle(color))")
        }
    }
}

/// The panels' tabs, kept by their raw values.
enum InfoTab: String {
    case orbit, spacecraft, instruments, imagery, passes, location

    /// `tab` where `tabs` has it, else the first: the one chosen last may be one this selection lacks.
    static func resolved(_ tab: InfoTab, among tabs: [InfoTab]) -> InfoTab {
        tabs.contains(tab) ? tab : tabs[0]
    }
}

/// The web app's tab row, over the tabs a selection has, the Passes tab with the
/// count its list shows.
private struct TabPicker: View {
    let tabs: [InfoTab]
    @Binding var tab: InfoTab
    let subject: PassSubject
    let clock: ViewerClock
    let passes: PassModel
    /// The Imagery tab's count, of its cards.
    var imageryCount = 0
    @AppStorage("showPastPasses") private var showsPast = false

    var body: some View {
        // Once a second, as the list it counts.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let now = clock.now()
            let count = subject.passes(in: passes, at: now).passes.visible(at: now, past: showsPast).count
            SegmentedTabs(
                selection: Binding {
                    InfoTab.resolved(tab, among: tabs)
                } set: {
                    tab = $0
                },
                tabs: tabs.map { ($0, $0.rawValue.capitalized, $0 == .passes ? count : $0 == .imagery ? imageryCount : 0) })
        }
    }
}

extension View {
    /// A bar's title at its leading edge, as the web app's, where the bar centres
    /// a title narrower than the room it has: asking for more than there is, it
    /// is given all of it, and is cut short within it.
    fileprivate func leadingTitle() -> some View {
        frame(minWidth: 0, idealWidth: 10_000, maxWidth: .infinity, alignment: .leading)
    }

    #if os(macOS)
        /// The card's title and buttons in a bar of its own, where an iPhone's
        /// navigation bar has them: a Mac's navigation stack has no bar, and hands
        /// both to the window's.
        fileprivate func cardHeader(@ViewBuilder title: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
            safeAreaBar(edge: .top, spacing: 0) {
                // The tool panels' title row: their close button, and a rule under it.
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        title()
                        Group {
                            actions()
                        }
                        .titleRowButton(side: PanelMetrics.row)
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
    #endif

    /// The tab row, and what is over it, pinned under the title: the web app's tab
    /// bodies scroll under theirs.
    fileprivate func tabBar(@ViewBuilder _ content: () -> some View) -> some View {
        // The cards as close under the tabs as when the tabs were the list's first row.
        contentMargins(.top, 16, for: .scrollContent).safeAreaBar(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            // The cards' edge.
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }

    /// The tab's cards raised off the panel, as a sheet's are: the iPad's card is
    /// not a sheet, and its rows were the panel's own colour.
    fileprivate func raisedRows() -> some View {
        listRowBackground(Color.panelRaised)
    }

    /// What switching an alert said, here where it was switched: on a phone the
    /// panel is a sheet over the bottom of the screen, where the session's notices are.
    fileprivate func alertNotice(_ alerts: PassAlerts) -> some View {
        overlay(alignment: .bottom) {
            if let message = alerts.message {
                NoticeBanner(text: message).padding(.bottom, 12)
            }
        }
    }
}

/// Replays the newest overpass the panel's Passes table records by day, with its granules.
private struct ReplayLatestButton: View {
    let session: Session
    let recorded: RecordedOverpasses

    var body: some View {
        if session.observer == nil, let latest = recorded.latest {
            Button("Replay the last imaged overpass", systemImage: "clock.arrow.circlepath") {
                session.replay.replay(latest, among: recorded.recorded)
            }
            .help("Replay the last imaged overpass: \(latest.satellite) over \(latest.station)")
        }
    }
}

/// A panel's Track, or Stop tracking while it is followed: the camera flies there,
/// or back. None in the sky view, which follows nothing: the web app hides Track there.
private struct TrackButton: View {
    let session: Session
    let target: Selection

    var body: some View {
        if session.observer == nil {
            let isTracked = session.tracked == target
            Button(isTracked ? "Stop tracking" : "Track", systemImage: isTracked ? "video.slash" : "video") {
                if isTracked {
                    session.stopTracking(animated: true)
                } else {
                    session.follow(target, animated: true)
                }
            }
            .tooltip(isTracked ? "Stop tracking" : "Track entity")
        }
    }
}

/// The Orbit tab's live position, worked out once a second for all four rows, so they
/// are of one instant. A TimelineView in a List takes a row, so each row had its own.
private struct PositionSection: View {
    let satnum: String
    let propagator: SGP4Propagator?
    let clock: ViewerClock
    @State private var position: LivePosition?

    var body: some View {
        Section("Position") {
            ForEach(PositionRow.allCases, id: \.self) { row in
                FactRow(label: row.label, value: position.map(row.value) ?? "–")
                    .monospacedDigit()
            }
        }
        .task(id: satnum) {
            while !Task.isCancelled {
                position = try? propagator?.livePosition(epochMilliseconds: clock.now())
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// The Orbit tab's live position, to two decimals as on the web.
private enum PositionRow: CaseIterable {
    case latitude, longitude, altitude, velocity

    var label: String {
        switch self {
        case .latitude: "Latitude"
        case .longitude: "Longitude"
        case .altitude: "Altitude"
        case .velocity: "Velocity"
        }
    }

    func value(_ position: LivePosition) -> String {
        switch self {
        case .latitude: "\(Formats.fixed(position.latitude, 2))°"
        case .longitude: "\(Formats.fixed(position.longitude, 2))°"
        case .altitude: "\(Formats.fixed(position.height / 1000, 2)) km"
        case .velocity: "\(Formats.fixed(position.speed, 2)) km/s"
        }
    }
}

/// A ground station's panel: every active satellite's passes over it, and where it
/// is, a tab each. Passes come first, so a station opens on them.
struct StationPanel: View {
    let station: GroundStation
    let session: Session
    @AppStorage("infoPanelTab") private var tab = InfoTab.orbit
    @State private var renaming = false
    @State private var draftName = ""
    /// What the active satellites' granule layers recorded over it.
    @State private var recorded = RecordedOverpasses()
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The active satellites' granule layers over this station.
    private var recordedPairs: [RecordedOverpasses.Pair] {
        RecordedOverpasses.pairs(satellites: session.catalog.activeEntries, stations: [station])
    }

    private static let tabs: [InfoTab] = [.passes, .location]

    var body: some View {
        NavigationStack {
            let shownTab = InfoTab.resolved(tab, among: Self.tabs)
            ScrollViewReader { scroller in
                List {
                    Group {
                        switch shownTab {
                        case .location:
                            Section {
                                FactRow(label: "Name", value: station.displayName)
                                FactRow(label: "Latitude", value: "\(Formats.fixed(station.latitude, 2))°")
                                FactRow(label: "Longitude", value: "\(Formats.fixed(station.longitude, 2))°")
                            }
                        default:
                            PassesSections(
                                subject: .station(station, session.catalog.activeEntries), clock: session.clock, passes: session.passes, recorded: recorded,
                                replay: session.replay, scroller: scroller)
                        }
                    }
                    .raisedRows()
                }
                .id(shownTab)
                .tabBar {
                    TabPicker(
                        tabs: Self.tabs, tab: $tab, subject: .station(station, session.catalog.activeEntries), clock: session.clock, passes: session.passes)
                }
            }
            .panelList()
            .alertNotice(session.alerts)
            .task(id: recordedPairs.map(\.key)) {
                await recorded.follow(recordedPairs)
            }
            // A replay the globe menu asked for, once this table has listed what this
            // station records: the panel's state outlives a change of station.
            .onChange(of: session.replay.latestRequest == station.id && recorded.isSettled(for: recordedPairs), initial: true) { _, ready in
                guard ready else {
                    return
                }
                session.replay.latestRequest = nil
                if let latest = recorded.latest {
                    session.replay.replay(latest, among: recorded.recorded)
                } else {
                    session.show("Nothing to replay: no overpass by day recorded in the last 30 days.")
                }
            }
            #if os(macOS)
                .cardHeader {
                    title
                } actions: {
                    ReplayLatestButton(session: session, recorded: recorded)
                    stationActions
                    skyActions
                    Button("Close", systemImage: "xmark") { session.select(nil) }
                }
            #else
                .navigationTitle(station.displayName)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .title) {
                        title
                    }
                    if sizeClass == .compact {
                        // A phone's bar fits the name beside three buttons: six left it none.
                        ToolbarItemGroup(placement: .primaryAction) {
                            if !session.passes.isVisiting(station.id) {
                                alertButton
                            }
                            Menu("More", systemImage: "ellipsis") {
                                if session.passes.isVisiting(station.id) {
                                    saveButton
                                } else {
                                    renameButton
                                }
                                ReplayLatestButton(session: session, recorded: recorded)
                                skyActions
                            }
                        }
                    } else {
                        // By what they do: the station itself, where to look from, and away.
                        ToolbarItemGroup(placement: .primaryAction) {
                            stationActions
                        }
                        ToolbarSpacer(.fixed, placement: .primaryAction)
                        ToolbarItemGroup(placement: .primaryAction) {
                            ReplayLatestButton(session: session, recorded: recorded)
                            skyActions
                        }
                    }
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        Button("Close", systemImage: "xmark") { session.select(nil) }
                    }
                }
            #endif
            .alert("Rename station", isPresented: $renaming) {
                TextField("unnamed", text: $draftName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") {
                    var renamed = station
                    renamed.name = draftName
                    session.passes.update(renamed)
                }
            }
        }
    }

    /// The station's name.
    private var title: some View {
        Text(station.displayName)
            .font(.panelHeadline)
            .lineLimit(1)
            .leadingTitle()
    }

    /// The station itself: a station a link brought is the link's until saved, and
    /// alerts and names are for the user's own, which persist.
    @ViewBuilder private var stationActions: some View {
        if session.passes.isVisiting(station.id) {
            saveButton
        } else {
            renameButton
            alertButton
        }
    }

    private var saveButton: some View {
        Button("Save station", systemImage: "plus.circle") { session.passes.save(station.id) }
    }

    private var renameButton: some View {
        Button("Rename", systemImage: "pencil") {
            draftName = station.name ?? ""
            renaming = true
        }
    }

    private var alertButton: some View {
        AlertButton(subject: .station(station.id), satellites: session.catalog.activeEntries, session: session)
    }

    /// Where to look from.
    @ViewBuilder private var skyActions: some View {
        Button("View the sky from here", image: .lucideTelescope) { session.enterSky(at: station.id) }
            .tooltip("View the sky from here")
        TrackButton(session: session, target: .station(station.id))
    }
}

/// Notifications for the passes the panel lists, on or off.
private struct AlertButton: View {
    let subject: PassAlert.Subject
    let satellites: [CatalogEntry]
    let session: Session
    @State private var needsStation = false

    var body: some View {
        let alerts = session.alerts
        let catalog = session.catalog.catalog
        let isOn = alerts.isOn(subject, in: catalog)
        Button(isOn ? "Stop notifying" : "Notify for upcoming passes", systemImage: isOn ? "bell.fill" : "bell") {
            // Notifications are predicted over the saved stations alone.
            guard isOn || !session.passes.saved.isEmpty else {
                needsStation = true
                return
            }
            Task {
                if isOn {
                    await alerts.turnOff(subject, in: catalog)
                } else {
                    await alerts.turnOn(subject, satellites: satellites, in: catalog)
                }
            }
        }
        .tooltip(isOn ? "Stop notifying" : "Notify for upcoming passes")
        .alert("Ground station required", isPresented: $needsStation) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Add a ground station to be notified of passes over it.")
        }
    }
}

/// A fact as the web app's tables show one: the label, and the value right-aligned
/// beside it, wrapping there. LabeledContent stacked a value too long for its line under
/// the label, flush left.
private struct FactRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            // Fixed: a layout priority alone still let a long value squeeze the label away.
            Text(label)
                .fixedSize()
            Spacer(minLength: 0)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        // One element, "<label>, <value>", as LabeledContent read.
        .accessibilityElement(children: .combine)
    }
}

/// The element set as served: two TLE lines, or the OMM's orbital fields.
private struct ElementSetSection: View {
    let elements: SatelliteDetails.Elements

    var body: some View {
        switch elements {
        // The epoch is a row: in the header it wrapped onto a second line.
        case .tle(let epoch, let lines):
            Section("Element set") {
                FactRow(label: "Epoch", value: "\(epoch) UTC")
                Text(lines)
                    .font(.panelCaption.monospaced())
                    .textSelection(.enabled)
            }
        case .omm(let epoch, let rows):
            Section("Element set") {
                FactRow(label: "Epoch", value: "\(epoch) UTC")
                ForEach(rows, id: \.label) { row in
                    FactRow(label: row.label, value: row.value)
                        .font(.panelCaption.monospaced())
                }
            }
        }
    }
}
