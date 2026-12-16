import SatvisCore
import SatvisRender
import SwiftUI

extension FocusedValues {
    /// The window's panels, Bookmarks among them, and Hide UI, while it is in
    /// front: the window's state, not the session's.
    @Entry var windowChrome: Binding<WindowChrome>?
    /// The sheet the window shows over the globe, for an item to open one.
    @Entry var appSheet: Binding<AppSheet?>?
}

/// The Mac's menu bar: the menu column's entries, the projection, the sky view and
/// the base map, what is selected, the clock, the bookmarks and the links, with
/// their shortcuts.
struct SatvisCommands: Commands {
    let session: Session
    @FocusedBinding(\.windowChrome) private var window
    @FocusedBinding(\.appSheet) private var sheet
    @Environment(\.openWindow) private var openWindow

    /// The column's panels after Satellites, numbered in its order.
    private static let numbered: [ToolPanel] = [.components, .map, .locations, .globe, .sky, .graphics]

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Satvis") { openWindow(id: SatvisApp.aboutWindow) }
        }
        // One window, as on the iPhone (SatvisApp).
        CommandGroup(replacing: .newItem) {}
        // Not ⌘C, which copies the text selected in a field.
        CommandGroup(after: .pasteboard) {
            Button("Copy Link to This View") {
                Platform.copy(session.link(sharing: true).url(site: session.site).absoluteString)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            ForEach(Array(Self.numbered.enumerated()), id: \.element) { index, panel in
                Button(panel.title) { window?.toggle(panel) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            .disabled(window == nil)
            Divider()
            Button("3D Globe") { session.choose(.threeD) }
                .keyboardShortcut("1", modifiers: [.command, .control])
            Button("2D Map") { session.choose(.twoD) }
                .keyboardShortcut("2", modifiers: [.command, .control])
            skyView
            Picker(
                "Base Map",
                selection: Binding {
                    session.baseLayer
                } set: {
                    session.baseLayer = $0
                }
            ) {
                ForEach(BaseLayer.allCases, id: \.self) { layer in
                    Text(layer.title).tag(layer)
                }
            }
            Button(session.observer != nil ? "Leave the Sky View" : "Home View") { session.goHome() }
            // A Mac's window is laid out at the regular width (SatvisApp).
            Button(window?.showsUI == false ? "Show UI" : "Hide UI") { window?.toggleUI(compact: false) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(window == nil)
            Divider()
        }
        CommandMenu("Satellite") {
            Button("Find Satellite…") { window?.reveal(.satellites) }
                .keyboardShortcut("f")
                .disabled(window == nil)
            Button("Add Custom Satellites…") { sheet = AppSheet.customSatellites }
                .disabled(window == nil)
            Divider()
            track
            info
        }
        CommandMenu("Time") {
            time
        }
        CommandMenu("Bookmarks") {
            Button("Show Bookmarks") { window?.reveal(.bookmarks) }
                .keyboardShortcut("b")
                .disabled(window == nil)
            Button("Save This View") { Task { await session.saveHere() } }
                .keyboardShortcut("d")
                .disabled(session.here.query.isEmpty)
            Button("Default View") { session.openDefaultView() }
                .disabled(session.here.query.isEmpty)
            if !session.bookmarks.saved.isEmpty {
                Divider()
                ForEach(session.bookmarks.saved) { bookmark in
                    Button(bookmark.name) { session.open(bookmark) }
                }
            }
            if !session.featured.isEmpty {
                Divider()
                Menu("Featured") {
                    ForEach(session.featured) { bookmark in
                        Button(bookmark.name) { session.open(bookmark) }
                    }
                }
            }
        }
        CommandGroup(replacing: .help) {
            Link("Satvis Website", destination: URL(string: "https://satvis.space/")!)
            Link("Source Code on GitHub", destination: URL(string: "https://github.com/Flowm/satvis/")!)
            Link("Privacy", destination: session.privacyPolicy)
        }
    }

    /// The clock deck's controls. Not the space bar alone, which the globe plays and
    /// pauses with: as a menu's key it would be taken from every text field.
    @ViewBuilder private var time: some View {
        let clock = session.clock
        Button(clock.clock.isPlaying ? "Pause" : "Play") { clock.togglePlaying() }
            .keyboardShortcut("p", modifiers: [.command, .option])
        // A rung of the speed ladder each, as its arrow keys step it on the web.
        Button("Faster") { clock.step(rungs: 1) }
            .keyboardShortcut("]")
            .disabled(clock.clock.multiplier(steppedBy: 1) == nil)
        Button("Slower") { clock.step(rungs: -1) }
            .keyboardShortcut("[")
            .disabled(clock.clock.multiplier(steppedBy: -1) == nil)
        Divider()
        // The time and the speed together, as the deck's reset. Never disabled: a
        // paused clock leaves the present a minute on with no state changing for
        // the menu to follow.
        Button("Back to Now") { clock.goLive() }
            .keyboardShortcut("\\")
    }

    /// Looking up from a place, as the Sky panel's rows do.
    private var skyView: some View {
        Menu("Sky View") {
            Button("Look Up from My Location") { Task { await session.lookUpFromHere() } }
            // The Geolocation station is My location's, so it has no item of its own.
            ForEach(session.passes.stations.filter { $0.name != StationList.geolocation }) { station in
                Button("Look Up from \(station.displayName)") { session.enterSky(at: station.id) }
            }
            if session.observer != nil {
                Divider()
                Button("Back to the Globe") { session.leaveSky() }
            }
        }
    }

    /// Follows what is selected, or stops following, as its panel's Track button
    /// does; nothing is followed in the sky view.
    @ViewBuilder private var track: some View {
        let selection = session.selection
        if let tracked = session.tracked, selection == nil || selection == tracked {
            Button("Stop Tracking") { session.stopTracking(animated: true) }
                .keyboardShortcut("t")
        } else {
            Button("Track") {
                if let selection {
                    session.follow(selection, animated: true)
                }
            }
            .keyboardShortcut("t")
            .disabled(selection == nil || session.observer != nil)
        }
    }

    /// Closes the info card, or opens the one of what is followed.
    @ViewBuilder private var info: some View {
        if session.selection != nil {
            Button("Close Info") { session.select(nil) }
                .keyboardShortcut("i")
        } else {
            Button("Show Info") { session.select(session.tracked) }
                .keyboardShortcut("i")
                .disabled(session.tracked == nil)
        }
    }
}
