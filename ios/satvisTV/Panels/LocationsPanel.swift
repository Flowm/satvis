import SatvisCore
import SwiftUI

/// The ground stations: each opens its card, and two ways to add one that need no typing.
struct LocationsPanel: View {
    let session: Session
    let chrome: TVChrome
    @State private var locating = false
    @State private var failed = false

    var body: some View {
        TVPanel(title: String(localized: "Locations")) {
            TVRow(title: String(localized: "Use my location"), detail: locating ? String(localized: "Finding…") : nil, image: .lucideLocateFixed) {
                locating = true
            }
            .disabled(locating)
            TVRow(title: String(localized: "Pick on the globe"), image: .lucideCrosshair) {
                session.leaveSky()
                session.setPicking(true)
                chrome.explore()
            }
            if failed {
                TVNote(String(localized: "No position came back. Check in Settings that Satvis may use your location, or pick a place on the globe."))
            }
            if session.passes.stations.isEmpty {
                TVNote(String(localized: "Add a location to see when satellites pass over it, and to look up at the sky from there."))
            }
            list(String(localized: "Saved"), session.passes.saved)
            list(String(localized: "From the scene"), session.passes.visiting)
        }
        // Ends with the panel: a position up to ten seconds late would take the remote.
        .task(id: locating) {
            if locating {
                await locate()
            }
        }
    }

    @ViewBuilder private func list(_ title: String, _ stations: [GroundStation]) -> some View {
        if !stations.isEmpty {
            TVHeading(title)
            ForEach(stations) { station in
                TVRow(title: station.displayName, detail: Formats.coordinates(station.latitude, station.longitude), image: .lucideMapPin) {
                    show(station.id)
                }
            }
        }
    }

    private func show(_ id: UUID) {
        session.select(.station(id))
        chrome.showCard()
    }

    private func locate() async {
        let here = await currentLocation()
        guard !Task.isCancelled, chrome.panel == .locations else {
            return
        }
        locating = false
        guard let here, let id = session.passes.setGeolocation(latitude: here.latitude, longitude: here.longitude) else {
            failed = true
            return
        }
        failed = false
        show(id)
    }
}
