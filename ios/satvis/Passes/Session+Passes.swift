import Foundation
import SatvisCore
import SatvisRender

extension Session {
    /// Keeps the passes of what is shown predicted around the clock, once a second:
    /// the selected satellite's, and every active one's while a station is selected
    /// or their links are drawn.
    func predictPasses(on globe: GlobeBinding) async {
        var linksKey: LinksKey?
        while !Task.isCancelled {
            let active = catalog.activeEntries
            // Past its budget only when switched back on, as on the web.
            let showsLinks = catalog.components.contains(.groundStationLink)
            // A satellite's panel and the links are over every station; a
            // station's panel over its own alone, which with thousands of
            // satellites and several stations is most of the work saved.
            var wanted: [String: CatalogEntry] = [:]
            if passes.hasStations {
                if case .satellite(let id) = selection, let entry = catalog.catalog.entries[id] {
                    wanted[id] = entry
                    await passes.refresh([entry], at: clock.now())
                }
                if case .station(let id) = selection, let station = passes.station(id) {
                    for entry in active {
                        wanted[entry.id] = entry
                    }
                    await passes.refresh(active, at: clock.now(), over: [station])
                }
                if showsLinks {
                    for entry in active {
                        wanted[entry.id] = entry
                    }
                    await passes.refresh(active, at: clock.now())
                }
            }
            await passes.keep(only: Array(wanted.values))
            // Rebuilt only when the passes or the satellites changed.
            let links = LinksKey(revision: passes.revision, satellites: showsLinks ? active.map(\.id) : [])
            if links != linksKey {
                linksKey = links
                globe.links = showsLinks ? passes.links(for: active) : []
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

private struct LinksKey: Equatable {
    var revision: Int
    var satellites: [String]
}
