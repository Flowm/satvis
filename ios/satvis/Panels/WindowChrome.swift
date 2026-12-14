import SwiftUI

/// What the menu column opens beside it, as the web app's toolbar panels
/// (`ToolbarPanel.vue`). The bookmarks are a sheet instead, and on a phone the
/// satellite browser: lists too long for a card.
enum ToolPanel: Hashable {
    case satellites, components, map, locations, globe, sky, graphics
    /// A sheet elsewhere; a panel on a Mac, as on the web.
    case bookmarks

    var title: LocalizedStringKey {
        switch self {
        case .satellites: "Satellites"
        case .components: "Components"
        case .map: "Map"
        case .locations: "Locations"
        case .globe: "Globe"
        case .sky: "Sky"
        case .graphics: "Graphics"
        case .bookmarks: "Bookmarks"
        }
    }

    /// Its card's width, or what the corner's buttons leave where that is less, as
    /// on a phone. Locations' is wider: a station's latitude and longitude stand
    /// side by side, and on a 402 pt phone the 282 pt left fits -122.2727. The
    /// satellite browser's and the Map panel's are the web app's: a satellite imagery
    /// row holds the name and its layers' buttons side by side.
    var cardWidth: CGFloat {
        switch self {
        case .locations, .satellites: 320
        case .map: 300
        // Three bookmark cards to a row.
        case .bookmarks: 520
        default: 260
        }
    }

    /// Whether it holds a list that scrolls itself, rather than rows the card scrolls.
    var scrollsItself: Bool {
        self == .satellites || self == .bookmarks
    }
}

/// What a window shows over the globe: the UI, the menu column and the panel
/// beside it, which goes with the column. The UI hidden hides both, and keeps
/// them as they were.
struct WindowChrome {
    /// The Graphics panel's Hide UI, as the web app's (`hideUI`).
    var showsUI = true
    var showsTools = false {
        didSet {
            if !showsTools {
                panel = nil
            }
        }
    }
    /// The panel open beside the menu column, if any.
    private(set) var panel: ToolPanel?

    /// Opens a panel, and the column for it, or closes it for nil.
    mutating func show(_ which: ToolPanel?) {
        if which != nil {
            showsTools = true
        }
        panel = which
    }

    /// Opens a panel, bringing the UI and the column back for it.
    mutating func reveal(_ which: ToolPanel) {
        showsUI = true
        show(which)
    }

    /// Opens a panel as `reveal` does, or closes it if it is open.
    mutating func toggle(_ which: ToolPanel) {
        if panel == which {
            panel = nil
        } else {
            reveal(which)
        }
    }

    /// Closes the panel, and on a compact width folds the column, for what happens
    /// next on the globe: a panel opened there would be under the column.
    mutating func clearTheGlobe(compact: Bool) {
        panel = nil
        if compact {
            showsTools = false
        }
    }

    /// Hides the menu column, its panel, the clock deck and the corner's buttons, for
    /// a picture of the globe. The menu closes first, so Show UI brings none of it back
    /// open, as on the web.
    mutating func hideUI(compact: Bool) {
        clearTheGlobe(compact: compact)
        showsUI = false
    }

    /// Hides the UI as `hideUI` does, or shows it again.
    mutating func toggleUI(compact: Bool) {
        if showsUI {
            hideUI(compact: compact)
        } else {
            showsUI = true
        }
    }
}

extension EnvironmentValues {
    /// How tall what a panel holds may be, under its title, where it scrolls itself;
    /// nil where it may be as tall as it is.
    @Entry var panelRoom: CGFloat?
    /// Whether the menu column shows its icons alone: on a phone, beside an open
    /// panel, as the web app's labels fold below 640 px.
    @Entry var toolNamesFolded = false
}
