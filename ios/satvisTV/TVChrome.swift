import Foundation
import Observation
import SatvisCore

/// What is over the globe, and whether the globe or the menu has the remote.
@Observable
final class TVChrome {
    /// Who has the remote.
    enum Place {
        /// The globe: swipes turn it, and nothing else can have the focus.
        case globe
        /// The menu bar and what it opened.
        case menu
    }

    /// Where the focus goes as something opens or closes.
    enum FocusTarget: Hashable {
        case bar(TVMenuItem)
        case panel
        case scene(Bookmark.ID)
        case card
    }

    private(set) var place = Place.menu
    /// What the menu bar has open.
    private(set) var panel: TVMenuItem?
    /// Where to put the focus next; the root view takes it up and clears it.
    var focusRequest: FocusTarget? = .bar(.explore)
    /// What the ring does on the globe, kept.
    private(set) var ring = RemoteRing(rawValue: UserDefaults.standard.string(forKey: ringKey) ?? "") ?? .zoom {
        didSet { UserDefaults.standard.set(ring.rawValue, forKey: Self.ringKey) }
    }
    /// Counts what brings the hint of the remote's buttons up again.
    private(set) var hints = 0
    /// A link to show as a code to scan: a TV has no browser to open it in.
    var link: ShownLink?
    /// Whether the search for a satellite is open.
    var isSearching = false
    /// Whether the card was opened from the globe, which its close goes back to.
    @ObservationIgnored private var cardFromGlobe = false

    private static let ringKey = "remoteRing"
    /// Milliseconds of the clock to a click left or right: the timeline's small step, as
    /// the Mac's arrow keys.
    static let skip = 600_000.0

    /// Hands the remote to the globe, over nothing but it.
    func explore() {
        // The benchmark's stays for a run that goes on, whose close would cancel it.
        if panel != .benchmark {
            panel = nil
        }
        place = .globe
        hints += 1
    }

    /// Brings the menu back, on Explore, or on the panel it kept.
    func showMenu() {
        place = .menu
        focusRequest = panel == nil ? .bar(.explore) : .panel
    }

    /// Opens the benchmark's panel, over whatever has the remote.
    func showBenchmark() {
        panel = .benchmark
        place = .menu
        focusRequest = .panel
    }

    /// Opens an entry's panel, or closes it where it is open.
    func toggle(_ item: TVMenuItem) {
        panel = panel == item ? nil : item
        if panel != nil {
            focusRequest = .panel
        }
    }

    func closePanel() {
        if let panel {
            focusRequest = .bar(panel == .benchmark ? .view : panel)
        }
        panel = nil
    }

    /// Puts the focus on the card of what was just selected.
    func showCard() {
        cardFromGlobe = place == .globe
        panel = nil
        place = .menu
        focusRequest = .card
    }

    /// The card has closed: back to where it was opened from.
    func cardClosed() {
        if cardFromGlobe {
            explore()
        } else {
            focusRequest = .bar(.explore)
        }
        cardFromGlobe = false
    }

    func switchRing() {
        ring = ring == .zoom ? .turn : .zoom
        hints += 1
    }
}

/// A link that is up as a code.
struct ShownLink: Identifiable {
    let url: URL
    var id: URL { url }
}

/// What the menu opens.
enum TVMenuItem: String, CaseIterable, Identifiable {
    case explore, scenes, satellites, locations, view, about
    /// Opened from View, and by a link or a launch that asks for it.
    case benchmark

    /// The entries along the bar.
    static let bar: [TVMenuItem] = [.explore, .scenes, .satellites, .locations, .view, .about]

    var id: Self { self }

    var title: String {
        switch self {
        case .explore: String(localized: "Explore")
        case .scenes: String(localized: "Scenes")
        case .satellites: String(localized: "Satellites")
        case .locations: String(localized: "Locations")
        case .view: String(localized: "View")
        case .about: String(localized: "About")
        case .benchmark: String(localized: "Benchmark")
        }
    }
}
