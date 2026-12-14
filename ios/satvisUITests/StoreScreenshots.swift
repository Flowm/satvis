import XCTest

// The App Store screenshots: the Bookmarks sheet's three featured bookmarks,
// opened from their cards as anyone would, so they show what one shows. Globe, sky,
// ISS: the first three are the search result's. Only scripts/screenshots.sh
// takes them, against BASE_URL, at the bookmark's `pictureAt` in the core config.

nonisolated final class StoreScreenshots: SatvisTestCase {
    @MainActor
    func testScreenshot1Globe() throws {
        let app = try openFeatured("Weather satellites")
        screenshot(app, "1Globe")
    }

    // Night in the Lauterbrunnen valley. The terrain refines a level at a time
    // from an empty cache, a few seconds a tile, on three simulators at once: 30 s
    // left an iPad's cliffs coarse.
    @MainActor
    func testScreenshot2Sky() throws {
        let app = try openFeatured("Sky over Lauterbrunnen", wait: 60)
        screenshot(app, "2Sky")
    }

    // Over the Tyrrhenian Sea, Italy beside it: over desert the station was hard
    // to make out.
    @MainActor
    func testScreenshot3ISS() throws {
        let app = try openFeatured("Follow the ISS")
        screenshot(app, "3ISS")
    }

    /// Launches on BASE_URL's site with its clock stopped at TIME (UTC), so
    /// that every device shows the same moment, opens the featured bookmark of that name from
    /// the Bookmarks sheet, which leaves a stopped clock where it is, and waits
    /// `wait` seconds for the tiles.
    @MainActor
    private func openFeatured(_ name: String, wait: UInt32 = 20) throws -> XCUIApplication {
        let environment = ProcessInfo.processInfo.environment
        guard environment["SCREENSHOTS"] != nil, let time = environment["TIME"] else {
            throw XCTSkip("Taken by scripts/screenshots.sh")
        }
        let app = XCUIApplication()
        if let site = environment["BASE_URL"] {
            app.launchEnvironment["SATVIS_API"] = site
        }
        // The default view, not the one the last shot left.
        app.launchEnvironment["SATVIS_LINK"] = "/"
        app.launchEnvironment["SATVIS_TIME"] = "\(time)Z"
        app.launch()
        openMenu(app)
        app.buttons["Bookmarks"].tap()
        // Labelled by its name first, then what it shows.
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), ")).firstMatch
        XCTAssert(card.waitForExistence(timeout: 30))
        card.tap()
        XCTAssert(app.navigationBars["Bookmarks"].waitForNonExistence(timeout: 10))
        sleep(wait)
        return app
    }

    /// Attaches the screen the app is on, status bar and all. Not always the main
    /// one: an iPhone Duo opened shows the app on its second, the inner display,
    /// a picture a pixel short each way, 2006 by 2852, and turned on its side by
    /// its orientation tag (`scripts/caption.swift` takes both).
    @MainActor
    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let window = app.windows.firstMatch.frame.size
        let shot =
            XCUIScreen.screens.lazy.map { $0.screenshot() }
            .first { abs($0.image.size.width - window.width) < 2 && abs($0.image.size.height - window.height) < 2 }
            ?? XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
