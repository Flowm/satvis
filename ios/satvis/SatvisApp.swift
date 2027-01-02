import SatvisCore
import SatvisData
import SatvisRender
import SwiftUI

@main
struct SatvisApp: App {
    @State private var session: Session

    /// `SATVIS_API` in the launch environment replaces satvis.space, e.g. a local
    /// worker at http://localhost:8787.
    static let site = ProcessInfo.processInfo.environment["SATVIS_API"].flatMap(URL.init(string:)) ?? WorkerClient.production

    #if os(macOS)
        /// The About window's id.
        static let aboutWindow = "about"
    #endif

    init() {
        let site = Self.site
        let loader = GroupLoader(repository: Self.repository(site: site))
        let custom = Self.customSatellites()
        _session = State(
            initialValue: Session(loader: loader, site: site, alerts: PassAlerts(loader: loader, customSatellites: custom), customSatellites: custom))
    }

    var body: some Scene {
        #if os(macOS)
            // One window, as on the iPhone: the app has one session, and a second
            // window would run it twice and take its globe over.
            // AppKit keeps its frame between launches ("NSWindow Frame globe").
            Window("Satvis", id: "globe") {
                ContentView(session: session)
                    .appTheme()
                    // A Mac has no size classes: its window is laid out as an iPad's,
                    // the menu column open and the info panel a card, as on the web.
                    .environment(\.horizontalSizeClass, .regular)
                    .environment(\.verticalSizeClass, .regular)
                    // An upright iPad mini's width, the narrowest the regular layout
                    // is drawn for: the column, a panel and the info card side by side.
                    .frame(minWidth: 744, minHeight: 600)
            }
            // The globe up to the window's top edge, under its buttons, which
            // the panels stay clear of in the safe area.
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1280, height: 800)
            .windowResizability(.contentMinSize)
            .commands { SatvisCommands(session: session) }
            // A window of its own, as a Mac app's About is, beside the globe.
            Window("About Satvis", id: Self.aboutWindow) {
                AboutView(session: session)
                    .appTheme()
                    .frame(minWidth: 420, minHeight: 480)
            }
            .defaultSize(width: 480, height: 720)
            .windowResizability(.contentMinSize)
        #else
            WindowGroup {
                ContentView(session: session)
                    // The launch screen's logo lifting off; a Mac has no launch screen.
                    .overlay { LaunchAnimation() }
                    .appTheme()
            }
            .backgroundTask(.appRefresh(PassAlerts.refreshTaskID)) { await refreshPassAlerts() }
        #endif
    }

    #if os(iOS)
        /// Element sets drift, and the four days ahead move on: predicts the pass
        /// notifications again from the newest. The next refresh is asked for
        /// first, so that one that runs out of time does not end the chain;
        /// `reschedule` asks again once the new notifications say when they run out.
        private func refreshPassAlerts() async {
            session.alerts.requestRefresh()
            await session.alerts.reschedule()
        }
    #endif

    private static func customSatellites() -> CustomSatelliteStorage {
        #if DEBUG
            if let storage = TestCatalog.customSatelliteStorage() {
                return storage
            }
        #endif
        return .applicationSupport()
    }

    private static func repository(site: URL) -> GroupRepository {
        #if DEBUG
            let snapshot = TestCatalog.store()
            let kept = TestCatalog.keptStore()
        #else
            let snapshot: PayloadStore? = nil
            let kept: PayloadStore? = nil
        #endif
        let store = kept ?? (try? PayloadStore.applicationSupport()) ?? PayloadStore(directory: URL.temporaryDirectory.appending(path: "GP"))
        return GroupRepository(client: WorkerClient(baseURL: site), store: store, snapshot: snapshot)
    }
}

extension View {
    /// Dark, as the web app is, with its cyan for what can be pressed, and what the panels
    /// keep of themselves with the app's settings.
    fileprivate func appTheme() -> some View {
        preferredColorScheme(.dark).tint(Color.panelAccent).defaultAppStorage(.app)
    }
}
