import Foundation
import SatvisCore
import SatvisRender

extension Session {
    /// The scene on screen as a bookmark would keep it: its preset's path and the
    /// parameters the web app's stores own.
    var here: SceneLink { here(foreseeing: false) }

    /// `foreseeing` as `link(sharing:withTime:foreseeing:)` does.
    func here(foreseeing: Bool) -> SceneLink {
        SceneLink(path: Bookmarks.path(preset: catalog.presetName), query: Bookmarks.ownedQuery(of: link(sharing: false, foreseeing: foreseeing).query))
    }

    /// The route's preset's featured bookmarks, in the config's order; none before the index.
    var featured: [Bookmark] {
        catalog.index?.featured(preset: catalog.presetName) ?? []
    }

    /// What a bookmark's card says, read against its own preset's defaults.
    func summary(_ scene: SceneLink) -> BookmarkSummary {
        Bookmarks.summarize(scene.query, presetDefaults: catalog.index?.presetDefaults(named: scene.preset) ?? [:])
    }

    /// Opens a bookmark's scene, carrying the link's parameters no store owns.
    /// Without a `time` it is live: a paused or fast clock at the present has none either.
    func open(_ scene: SceneLink, picturing bookmark: String? = nil) {
        let carried = Bookmarks.carriedItems(of: link(sharing: false).query)
        if scene.query["time"] == nil, ViewerClock.launchTime == nil {
            clock.goLive()
        }
        open(scene.link(carrying: carried), picturing: bookmark)
    }

    /// Opens a bookmark from the Bookmarks sheet, and pictures one of the device's
    /// that has no picture: an opened link left before it had loaded.
    func open(_ bookmark: Bookmark) {
        let unpictured = bookmark.kind != .featured && bookmarks.pictures[bookmark.id] == nil
        open(bookmark.scene, picturing: unpictured ? bookmark.id : nil)
    }

    /// The preset as it opens: every scene parameter dropped, the clock live.
    func openDefaultView() {
        open(SceneLink(path: here.path, query: [:]))
    }

    /// Saves the scene on screen, named after what it shows, with its picture.
    func saveHere() async -> Bookmark {
        let scene = here
        let picture = await renderer?.snapshot(width: Self.pictureWidth)
        return bookmarks.save(name: Bookmarks.defaultName(summary(scene)), scene: scene, picture: picture)
    }

    /// Pixels across a bookmark's picture: a card two columns wide at 3x, where
    /// the web app's 320 would be soft.
    private static let pictureWidth = 480

    /// Keeps the scene a link opened among the opened ones, unless it shows the
    /// preset as it opens or is among the featured and saved bookmarks, and pictures it.
    func record(_ opened: SceneLink) async {
        guard !opened.query.isEmpty, !(featured + bookmarks.saved).contains(where: { $0.scene == opened }) else {
            return
        }
        let link = bookmarks.recordOpened(name: Bookmarks.defaultName(summary(opened)), scene: opened)
        await picture(link.id, of: opened)
    }

    /// Pictures the scene `opened` for a bookmark once it has loaded: everything
    /// active drawn, the sky view landed, and three seconds for the tiles. Not if the
    /// user has moved on by then.
    func picture(_ bookmark: String, of opened: SceneLink) async {
        let start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(3))
        while ContinuousClock.now - start < .seconds(20) {
            let drawn = renderer.map { drawsActive && (observer == nil || $0.isSkySettled) } ?? false
            if drawn {
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        let now = here
        guard now.path == opened.path, Bookmarks.withoutTime(now.query) == Bookmarks.withoutTime(opened.query),
            let picture = await renderer?.snapshot(width: Self.pictureWidth)
        else {
            return
        }
        bookmarks.setPicture(bookmark, picture)
    }
}
