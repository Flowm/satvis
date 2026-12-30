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
                Task { await locate() }
            }
            .disabled(locating)
            TVRow(title: String(localized: "Pick on the globe"), image: .lucideCrosshair) {
                session.setPicking(true)
                chrome.explore()
            }
            if failed {
                TVNote(String(localized: "No position came back. Check in Settings that Satvis may use your location, or pick a place on the globe."))
            }
            if session.passes.stations.isEmpty {
                TVNote(String(localized: "Add a location to see when satellites pass over it, and to look up at the sky from there."))
            } else {
                TVHeading(String(localized: "Saved"))
                ForEach(session.passes.stations) { station in
                    TVRow(title: station.displayName, detail: Formats.coordinates(station.latitude, station.longitude), image: .lucideMapPin) {
                        show(station.id)
                    }
                }
            }
        }
    }

    private func show(_ id: UUID) {
        session.select(.station(id))
        chrome.showCard()
    }

    private func locate() async {
        locating = true
        defer { locating = false }
        guard let here = await currentLocation(), let id = session.passes.setGeolocation(latitude: here.latitude, longitude: here.longitude) else {
            failed = true
            return
        }
        failed = false
        show(id)
    }
}
