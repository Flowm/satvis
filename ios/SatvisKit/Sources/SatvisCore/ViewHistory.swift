import Foundation

/// The view's changes as the web app's history keeps them (ADR 0001, Writing): a
/// change to what a link carries is a step Undo takes back, as Back does on the web,
/// and Redo takes again; one that moves only the clock, or the replay's layer as the
/// catalog finds it, changes the step it is on instead. A link opened is one step,
/// however long it takes to show. The steps themselves are kept by the system's undo
/// manager, which takes them back and forth.
public struct ViewHistory: Sendable {
    /// A view to go back to, and what leaving it did, which the menu names
    /// ("Undo Track").
    public struct Step: Sendable, Hashable {
        /// With the time its clock showed as it was left.
        public var link: Link
        public var name: String

        public init(link: Link, name: String) {
            self.link = link
            self.name = name
        }
    }

    /// Steps kept, as a browser keeps a tab's last 50 pages.
    public static let depth = 50

    /// The view shown, without its time, and the clock it was shown with.
    private var shown: (view: Link, clock: SimulationClock)?
    /// The view the links being opened leave, with its time as they began.
    private var leaving: Link?

    public init() {}

    /// The view shown is `view` now, without its time, and the clock `clock`: the
    /// step back to the view before, at the time its clock showed at `real`, the
    /// wall clock's milliseconds, if the change makes one. A link's stations that
    /// leave it as they are `saved` among the user's own make none: nothing on
    /// screen changes, and no step back could take them out again (ADR 0009).
    public mutating func record(_ view: Link, clock: SimulationClock, at real: Double, saved: [LinkStation] = []) -> Step? {
        defer { shown = (view, clock) }
        guard let shown else {
            return nil
        }
        if Self.onlySaves(from: shown.view, to: view, saved: saved) {
            return nil
        }
        return step(from: shown.view, to: view, leaving: shown.view.at(SceneState.pinnedTime(of: shown.clock, at: real)))
    }

    /// A link begins to open, at `real`: the view it leaves is the one shown, at the
    /// time its clock shows now, however long the link takes.
    public mutating func beginOpening(at real: Double) {
        if let shown {
            leaving = shown.view.at(SceneState.pinnedTime(of: shown.clock, at: real))
        }
    }

    /// The links being opened are shown: the step back to the view they left,
    /// unless `makesStep` is false, as for a step taken back, which the undo manager
    /// has its own way back from.
    public mutating func endOpening(_ view: Link, clock: SimulationClock, makesStep: Bool) -> Step? {
        defer {
            shown = (view, clock)
            leaving = nil
        }
        guard makesStep, let shown, let leaving else {
            return nil
        }
        return step(from: shown.view, to: view, leaving: leaving)
    }

    private func step(from before: Link, to after: Link, leaving: Link) -> Step? {
        let moved = Self.moved(from: before, to: after)
        guard !moved.isSubset(of: Self.replaced) else {
            return nil
        }
        return Step(link: leaving, name: Self.name(moved, from: before, to: after))
    }

    /// The parameters whose values differ, but the time, and the route as `preset`.
    static func moved(from before: Link, to after: Link) -> Set<String> {
        func values(_ link: Link) -> [String: [String?]] {
            Dictionary(link.query.items.map { ($0.key, $0.values) }, uniquingKeysWith: +)
        }
        let (old, new) = (values(before), values(after))
        var moved = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] && $0 != "time" }
        if before.preset != after.preset {
            moved.insert("preset")
        }
        return moved
    }

    /// Whether `after` differs from `before` only by stations gone from `gs` that are
    /// among `saved`, compared as the link writes them.
    static func onlySaves(from before: Link, to after: Link, saved: [LinkStation]) -> Bool {
        let written = { (stations: [LinkStation]) in stations.compactMap { FieldKind<[LinkStation]>.stations.format([$0]) } }
        let parsed = { (link: Link) in written(link.query["gs"].flatMap(FieldKind<[LinkStation]>.stations.parse) ?? []) }
        let (old, new) = (parsed(before), parsed(after))
        let left = old.filter { !new.contains($0) }
        return moved(from: before, to: after) == ["gs"] && !left.isEmpty && new.allSatisfy(old.contains) && Set(left).isSubset(of: written(saved))
    }

    /// What the web app replaces its entry for: an older replay link gains its layer
    /// once the catalog loads.
    static let replaced: Set<String> = ["replaylayer"]

    /// What the menu calls a change: entering or leaving the sky view, or the
    /// projection, where that moved; else tracking; else what the panels call what
    /// moved; else a change of view.
    static func name(_ moved: Set<String>, from before: Link, to after: Link) -> String {
        if moved.contains("scene") {
            let (old, new) = (before.query["scene"], after.query["scene"])
            if new == "Sky" {
                return "Sky View"
            }
            if old == "Sky" {
                return "Leave the Sky View"
            }
            // Absent is the preset's, which the other one was not.
            return new == "2D" || (new == nil && old == "3D") ? "2D Map" : "3D Globe"
        }
        if moved.contains("track") {
            return after.query["track"]?.isEmpty == false ? "Track" : "Stop Tracking"
        }
        let panels = Set(moved.map { names[$0] ?? generalName })
        return panels.count == 1 ? panels.first! : generalName
    }

    static let generalName = "View Change"

    /// The panels' names for what their parameters set, in the menu's capitals.
    private static let names = [
        "elements": "Components",
        "tags": "Satellites",
        "sats": "Satellites",
        "xsats": "Satellites",
        "gs": "Locations",
        "overpass": "Overpass Mode",
        "layers": "Base Map",
        "imagery": "Satellite Imagery",
        "replay": "Overpass Replay",
        "terrain": "Terrain",
        "stars": "Star Map",
        "unseen": "Out of Sight",
        "camera": "Camera Mode",
        "pixelratio": "Pixel Ratio",
        "framerate": "Frame Rate",
        "fps": "FPS",
        "bench": "Benchmark",
        "benchscenes": "Benchmark",
    ]
}

extension Link {
    /// With `time` as a link records it, the minute; none for a live clock.
    fileprivate func at(_ time: Date?) -> Link {
        var link = self
        link.query.items.removeAll { $0.key == "time" }
        if let time {
            link.query.items.append(LinkQuery.Item(key: "time", values: [minuteISO(time)]))
        }
        return link
    }
}
