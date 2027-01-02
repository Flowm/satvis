import SatvisCore
import SatvisData
import SwiftUI

/// The Apple TV app (ADR 0025): the iPhone's session and globe under views of its own.
@main
struct SatvisTVApp: App {
    @State private var session = SatvisTVApp.makeSession()

    var body: some Scene {
        WindowGroup {
            RootView(session: session)
                .preferredColorScheme(.dark)
                .tint(Color.panelAccent)
        }
    }

    /// The session on satvis.space, or on `SATVIS_API` in the launch environment, and on
    /// the UI tests' catalog where the launch asks for it.
    private static func makeSession() -> Session {
        let site = ProcessInfo.processInfo.environment["SATVIS_API"].flatMap(URL.init(string:)) ?? WorkerClient.production
        #if DEBUG
            let (snapshot, kept, custom) = (TestCatalog.store(), TestCatalog.keptStore(), TestCatalog.customSatelliteStorage())
        #else
            let (snapshot, kept, custom): (PayloadStore?, PayloadStore?, CustomSatelliteStorage?) = (nil, nil, nil)
        #endif
        let store = kept ?? (try? PayloadStore.applicationSupport()) ?? PayloadStore(directory: URL.temporaryDirectory.appending(path: "GP"))
        let loader = GroupLoader(repository: GroupRepository(client: WorkerClient(baseURL: site), store: store, snapshot: snapshot))
        let customSatellites = custom ?? .applicationSupport()
        return Session(loader: loader, site: site, alerts: PassAlerts(), customSatellites: customSatellites)
    }
}
