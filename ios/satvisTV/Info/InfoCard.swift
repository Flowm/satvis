import SatvisCore
import SatvisRender
import SwiftUI

/// The card of the satellite or the station selected.
struct InfoCard: View {
    static let width: CGFloat = 640

    let session: Session
    let chrome: TVChrome

    var body: some View {
        Group {
            switch session.selection {
            case .satellite(let id):
                if let entry = session.catalog.catalog.entries[id] {
                    SatelliteCard(entry: entry, session: session, chrome: chrome).id(id)
                }
            case .station(let id):
                if let station = session.passes.station(id) {
                    StationCard(station: station, session: session, chrome: chrome).id(id)
                }
            case nil: EmptyView()
            }
        }
        .frame(width: Self.width)
        .panel(cornerRadius: 28)
        .environment(\.panelDensity, .dense)
    }
}

/// A card's button: an icon over its name.
private struct CardButton: View {
    let title: String
    let image: ImageResource
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(image).resizable().scaledToFit().frame(width: 30, height: 30)
                Text(title).font(.caption).lineLimit(1)
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color.white.opacity(0.08), in: .rect(cornerRadius: 18))
        }
        .buttonStyle(TVButtonStyle(isOn: isOn))
        .accessibilityLabel(title)
    }
}

/// Who a satellite is, its orbit, its spacecraft and its passes.
private struct SatelliteCard: View {
    let entry: CatalogEntry
    let session: Session
    let chrome: TVChrome
    @State private var tab = Tab.orbit

    private enum Tab: String, CaseIterable {
        case orbit, spacecraft, passes
    }

    var body: some View {
        let propagator = try? SGP4Propagator(entry.record.meanElements)
        let isTracked = session.tracked == .satellite(entry.id)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Text((["#\(entry.satnum)"] + SatelliteDetails.chips(entry.record, propagator: propagator)).joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 14) {
                if session.observer == nil {
                    CardButton(title: isTracked ? String(localized: "Stop following") : String(localized: "Follow"), image: .lucideVideo, isOn: isTracked) {
                        if isTracked {
                            session.stopTracking(animated: true)
                        } else {
                            session.follow(.satellite(entry.id), animated: true)
                        }
                    }
                }
                CardButton(title: String(localized: "Hide"), image: .lucideEyeOff) {
                    session.select(nil)
                    session.catalog.setSatellite(entry, enabled: false)
                }
                .disabled(isTracked)
            }
            HStack(spacing: 6) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Button {
                        self.tab = tab
                    } label: {
                        Text(tab.rawValue.capitalized).font(.caption).frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(TVButtonStyle(isOn: self.tab == tab))
                    .accessibilityAddTraits(self.tab == tab ? .isSelected : [])
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    switch tab {
                    case .orbit:
                        LivePositionFacts(propagator: propagator, clock: session.clock)
                        facts(SatelliteDetails.orbitFacts(entry.record, propagator: propagator))
                    case .spacecraft:
                        if let file = entry.record.model?.file {
                            SatelliteModelView(modelFile: file, name: entry.name, context: session.closeUpContext)
                                .clipShape(.rect(cornerRadius: 18))
                                .padding(.bottom, 10)
                        }
                        facts(SatelliteDetails.spacecraftFacts(entry.record))
                    case .passes:
                        PassList(subject: .satellite(entry), session: session, chrome: chrome)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .padding(28)
    }

    private func facts(_ rows: [(String, String)]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            TVFact(label: row.0, value: row.1)
        }
    }
}

/// Where a satellite is, once a second.
private struct LivePositionFacts: View {
    let propagator: SGP4Propagator?
    let clock: ViewerClock

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let position = try? propagator?.livePosition(epochMilliseconds: clock.now())
            VStack(spacing: 2) {
                TVFact(label: String(localized: "Position"), value: position.map { Formats.coordinates($0.latitude, $0.longitude) } ?? "–")
                TVFact(label: String(localized: "Altitude"), value: position.map { "\(Formats.fixed($0.height / 1000, 1)) km" } ?? "–")
                TVFact(label: String(localized: "Velocity"), value: position.map { "\(Formats.fixed($0.speed, 2)) km/s" } ?? "–")
            }
        }
    }
}

/// A station: looking up from it, following it, and what passes over it.
private struct StationCard: View {
    let station: GroundStation
    let session: Session
    let chrome: TVChrome

    var body: some View {
        let isTracked = session.tracked == .station(station.id)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(station.displayName).font(.headline).lineLimit(1)
                Text(Formats.coordinates(station.latitude, station.longitude)).font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 14) {
                CardButton(title: String(localized: "Look up"), image: .lucideTelescope, isOn: session.observer == station.id) {
                    session.enterSky(at: station.id)
                    chrome.explore()
                }
                if session.observer == nil {
                    CardButton(title: isTracked ? String(localized: "Let go") : String(localized: "Go there"), image: .lucideVideo, isOn: isTracked) {
                        if isTracked {
                            session.stopTracking(animated: true)
                        } else {
                            session.follow(.station(station.id), animated: true)
                        }
                    }
                }
                if session.passes.isVisiting(station.id) {
                    CardButton(title: String(localized: "Save"), image: .lucideMapPinPlus) { session.passes.save(station.id) }
                } else {
                    CardButton(title: String(localized: "Remove"), image: .lucideEyeOff) {
                        session.select(nil)
                        session.removeStation(station.id)
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    PassList(subject: .station(station, session.catalog.activeEntries), session: session, chrome: chrome)
                }
                .padding(.vertical, 6)
            }
        }
        .padding(28)
    }
}
