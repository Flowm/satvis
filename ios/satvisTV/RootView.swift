import SatvisCore
import SatvisRender
import SwiftUI

/// The globe with the menu bar along the bottom, the panel an entry opens on the left and
/// the card of what is selected on the right; or the globe alone, with the remote. Views
/// only: what they do is the session's.
struct RootView: View {
    let session: Session
    @State private var chrome = TVChrome()
    @FocusState private var focus: TVChrome.FocusTarget?
    /// What the search was closed on.
    @State private var found: CatalogEntry?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            GlobeStage(session: session, chrome: chrome)
            overlays
        }
        .background(.black)
        // Nil at the menu's top level, where Back leaves for the Home Screen, as App
        // Review asks; on the globe its view takes the button first.
        .onExitCommand(perform: back)
        .onPlayPauseCommand { session.clock.togglePlaying() }
        .onChange(of: chrome.focusRequest, initial: true) { _, request in
            guard let request else {
                return
            }
            // Once what is to have it is on screen.
            Task {
                try? await Task.sleep(for: .milliseconds(60))
                focus = request
                chrome.focusRequest = nil
            }
        }
        .fullScreenCover(isPresented: $chrome.isSearching, onDismiss: showFound) {
            SearchView(session: session) { entry in
                found = entry
                chrome.isSearching = false
            }
        }
        .fullScreenCover(item: $chrome.link) { LinkCodeView(url: $0.url) }
        .environment(
            \.openURL,
            OpenURLAction { url in
                chrome.link = ShownLink(url: url)
                return .handled
            }
        )
        .task {
            // No device here is known to hold the 2K star map's 129 MiB beside the tiles.
            await session.run()
        }
        .task {
            for await _ in Platform.memoryWarnings() {
                session.renderer?.trimMemory()
            }
        }
        .onOpenURL { session.open(Link($0.absoluteString), records: true) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: session.becameActive()
            case .background: session.enteredBackground()
            default: break
            }
        }
        // Gone while its card was open, as when its group's newer copy has it no more.
        .onChange(of: session.selection) { old, new in
            if old != nil, new == nil, chrome.place == .menu, chrome.panel == nil {
                chrome.cardClosed()
            }
        }
    }

    private var overlays: some View {
        ZStack {
            VStack {
                if let notice = session.notice {
                    Text(notice)
                        .font(.callout)
                        .padding(.horizontal, 32)
                        .padding(.vertical, 18)
                        .panel(cornerRadius: 24)
                }
                Spacer()
            }
            if chrome.place == .menu {
                VStack(spacing: 28) {
                    HStack(alignment: .bottom, spacing: 0) {
                        panel
                        Spacer(minLength: 0)
                        if session.selection != nil {
                            InfoCard(session: session, chrome: chrome)
                                .focusSection()
                                .focused($focus, equals: .card)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    MenuBar(session: session, chrome: chrome, focus: $focus)
                        .focusSection()
                }
                .transition(.opacity)
            } else {
                ExploreHints(session: session, chrome: chrome)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.25), value: chrome.place)
        .animation(.smooth(duration: 0.25), value: chrome.panel)
        .animation(.smooth(duration: 0.25), value: session.selection)
        // In sight of the map while its terrain draws OpenStreetMap's data, as their
        // attribution guidelines ask; there is no tapping it here.
        .overlay(alignment: .topTrailing) {
            if session.mapCredits.contains(.openStreetMap) {
                Text(verbatim: "© OpenStreetMap")
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.7))
                    .shadow(color: .black, radius: 3)
                    .offset(y: -34)
            }
        }
    }

    @ViewBuilder private var panel: some View {
        if let item = chrome.panel {
            Group {
                switch item {
                case .explore: EmptyView()
                case .scenes: ScenesPanel(session: session, chrome: chrome, focus: $focus)
                case .satellites: SatellitesPanel(session: session, chrome: chrome).focused($focus, equals: .panel)
                case .locations: LocationsPanel(session: session, chrome: chrome).focused($focus, equals: .panel)
                case .view: ViewPanel(session: session).focused($focus, equals: .panel)
                case .about: AboutPanel(session: session).focused($focus, equals: .panel)
                }
            }
            .focusSection()
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    /// Opens what the search found, once that has closed: until then its card cannot take the focus.
    private func showFound() {
        guard let entry = found else {
            return
        }
        found = nil
        session.catalog.activate(entry)
        session.select(.satellite(entry.id))
        chrome.showCard()
    }

    /// Back: closes the panel, then the card, then leaves the sky view; nil once there is
    /// nothing left to close.
    private var back: (() -> Void)? {
        if chrome.place == .globe {
            return chrome.showMenu
        }
        if chrome.panel != nil {
            return chrome.closePanel
        }
        if session.selection != nil {
            return { session.select(nil) }
        }
        if session.observer != nil {
            return session.leaveSky
        }
        return nil
    }
}
