import SatvisCore
import SwiftUI

struct GlobeTools: View {
    let session: Session
    @Binding var chrome: WindowChrome
    @Binding var openSheet: AppSheet?
    @Binding var menuFrame: CGRect?
    let cornerFrame: CGRect?
    let deckFrame: CGRect?
    let pickFromLocations: () -> Void
    let open: (Selection) -> Void

    @State private var toolsFrame: CGRect?
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        GeometryReader { _ in
            HStack(alignment: .top, spacing: PanelMetrics.gap) {
                ToolMenu(isOpen: $chrome.showsTools, maxHeight: panelMaxHeight) {
                    // The web app's menu column: its entries, icons, order and hints.
                    ToolEntry(
                        title: "Bookmarks", image: .lucideBookmark, hint: "Featured and saved views, links you opened, and the way back to the default view",
                        isSelected: chrome.panel == .bookmarks
                    ) {
                        #if os(macOS)
                            chrome.toggle(.bookmarks)
                        #else
                            openSheet = .bookmarks
                        #endif
                    }
                    // A panel where there is room, as on the web; on a phone a sheet.
                    ToolEntry(title: "Satellites", image: .lucideOrbit, hint: "Search and pick which satellites to show", isSelected: chrome.panel == .satellites) {
                        if sizeClass == .regular {
                            chrome.toggle(.satellites)
                        } else {
                            openSheet = .browser
                        }
                    }
                    entry(.components, image: .lucideSatellite, hint: "Orbits, ground tracks, labels and sensor cones")
                    entry(.map, image: .lucideLayers, hint: "Basemap and terrain")
                    entry(.locations, image: .lucideMapPin, hint: "Ground stations, for pass predictions and the sky view")
                    entry(.globe, image: .lucideGlobe, hint: "The globe's projection, and the camera")
                    entry(.sky, image: .lucideTelescope, hint: "Look up from a ground station and see what passes over")
                    entry(.graphics, image: .lucideGauge, hint: "Hiding the UI, quality and performance")
                    // The web app's About button, kept off the corner, which holds
                    // the ways back alone.
                    ToolEntry(title: "About", image: .lucideInfo, hint: "What Satvis is, what it does, where its data comes from, and its credits") {
                        #if os(macOS)
                            openWindow(id: SatvisApp.aboutWindow)
                        #else
                            openSheet = .about
                        #endif
                    }
                }
                .environment(\.toolNamesFolded, !roomy && chrome.panel != nil)
                .reportsFrame { menuFrame = $0 }
                if let panel = chrome.panel {
                    ToolPanelView(panel: panel, maxHeight: panelMaxHeight, onClose: { chrome.show(nil) }) {
                        switch panel {
                        case .satellites:
                            // Closed under the info card, as the web app's.
                            BrowserPanel(catalog: session.catalog, onAddCustom: { openSheet = .customSatellites }) { open(.satellite($0.id)) }
                        case .components: ComponentsPanel(catalog: session.catalog)
                        case .map: MapPanel(session: session) { open(.satellite($0.id)) }
                        case .locations: LocationsPanel(passes: session.passes, onPick: pickFromLocations) { open(.station($0)) }
                        case .globe: GlobePanel(session: session)
                        case .sky: SkyPanel(session: session)
                        case .graphics: GraphicsPanel(session: session) { chrome.hideUI(compact: sizeClass != .regular) }
                        case .bookmarks: BookmarksView(session: session) { chrome.show(nil) }
                        }
                    }
                    .id(panel)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                }
            }
            .animation(.snappy(duration: 0.2), value: chrome.panel)
            .frame(maxWidth: panelReach, alignment: .topLeading)
            .padding(PanelMetrics.edge)
        }
        .reportsFrame { toolsFrame = $0 }
    }

    /// An entry that opens its panel, or closes it if it is open.
    private func entry(_ which: ToolPanel, image: ImageResource, hint: LocalizedStringKey) -> some View {
        ToolEntry(title: which.title, image: image, hint: hint, isSelected: chrome.panel == which) {
            chrome.toggle(which)
        }
    }

    /// The menu column with its names, a gap and a 260 pt panel, and the margins.
    private static let roomForNames: CGFloat = 500

    /// Whether the column keeps its names beside a panel: only where both fit,
    /// which a phone's width does not.
    private var roomy: Bool {
        (toolsFrame?.width ?? 0) >= Self.roomForNames
    }

    /// How wide the column and a card beside it may be: short of the corner's
    /// buttons, which leave a card 282 pt on a 402 pt phone. Less the margin and a
    /// gap.
    private var panelReach: CGFloat? {
        guard let toolsFrame, let cornerFrame else {
            return nil
        }
        return max(cornerFrame.minX - toolsFrame.minX - PanelMetrics.edge - PanelMetrics.gap, 0)
    }

    /// How tall a panel may run: down to a gap above the clock deck, as the web app's,
    /// scrolling where it is longer.
    private var panelMaxHeight: CGFloat? {
        guard let toolsFrame, let deckFrame else {
            return nil
        }
        return max(deckFrame.minY - PanelMetrics.gap - toolsFrame.minY - PanelMetrics.edge, 0)
    }
}
