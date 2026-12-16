import XCTest

nonisolated final class SatelliteBrowserTests: SatvisTestCase {
    // With no worker to answer, the groups come from the copy on disk or the
    // test catalog, so the test needs no network.
    @MainActor
    func testFindsASatelliteWithoutTheWorker() {
        _ = search("METOP-C")
    }

    // A part of a catalog number finds its satellite, as on the web: METOP-C is 43689.
    @MainActor
    func testFindsASatelliteByPartOfItsNumber() {
        _ = search("4368", finding: "METOP-C")
    }

    // A search lists the groups it names first, as the web app's: "sat" finds Eutelsat
    // above INSAT-3D.
    @MainActor
    func testListsTheGroupsASearchNamesFirst() {
        let app = search("sat", finding: "INSAT-3D")
        let group = app.buttons["Show Eutelsat"]
        XCTAssert(group.exists)
        XCTAssertLessThan(group.frame.maxY, app.buttons["INSAT-3D"].frame.minY)
    }

    // A group a search finds switches as a whole, with its count, as the browser's group
    // rows do: the default preset shows the whole of Weather.
    @MainActor
    func testSwitchesAGroupASearchFinds() {
        let app = search("weather", finding: "Hide Weather")
        XCTAssert(app.staticTexts["74/74"].exists)
        app.buttons["Hide Weather"].tap()
        XCTAssert(app.buttons["Show Weather"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["0/74"].exists)
    }

    // A search result's info button switches it on and opens its panel.
    @MainActor
    func testOpensASatelliteFromTheBrowser() {
        let app = search("METOP-C")
        app.buttons["Details of METOP-C"].tap()
        XCTAssert(app.navigationBars["METOP-C"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Track"].exists)
        if isRoomy(app) {
            // The browser's panel closes under the card, as on the web.
            XCTAssert(app.searchFields["Search satellites"].waitForNonExistence(timeout: 5))
        } else {
            // On a phone the column stays folded, clear of the satellite's panel.
            XCTAssertEqual(menuToggle(app).label, "Menu")
        }
    }

    // Where there is room, Satellites is a panel beside the menu column, as on the
    // web: the globe stays in reach, its entry is lit, a group drills in, and the
    // entry closes it again.
    @MainActor
    func testBrowsesSatellitesBesideTheMenu() throws {
        let app = launch()
        openMenu(app)
        try XCTSkipIf(!isRoomy(app), "A compact width's browser is a sheet")
        let entry = app.buttons["Satellites"]
        entry.tap()
        let search = app.searchFields["Search satellites"]
        XCTAssert(search.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Done"].exists)
        XCTAssert(entry.isSelected)
        XCTAssert(app.buttons["Clear all"].exists)
        // Beside the column, not over it.
        XCTAssertGreaterThan(search.frame.minX, entry.frame.maxX)
        // Below the list's foot on an iPad mini in landscape, where the lazy list has
        // no row for it until scrolled to.
        let group = app.staticTexts["Weather"].firstMatch
        XCTAssert(app.staticTexts["Active"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<6 where !(group.exists && group.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssert(group.isHittable)
        group.tap()
        XCTAssert(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Details of '")).firstMatch.waitForExistence(timeout: 10))
        entry.tap()
        XCTAssert(search.waitForNonExistence(timeout: 5))
    }

    // The groups read A to Z, ignoring case, as the web app's `localeCompare` sorts
    // them: the index lists Eutelsat last, and code points put GNSS before Globalstar.
    @MainActor
    func testListsTheGroupsAToZ() {
        let app = launch()
        openFromMenu(app, "Satellites")
        let rows = ["Active", "Cubesat", "Eutelsat", "Globalstar", "GNSS"].map { app.staticTexts[$0].firstMatch }
        XCTAssert(rows[0].waitForExistence(timeout: 10))
        let tops = rows.map(\.frame.minY)
        XCTAssertEqual(tops, tops.sorted())
    }

    // A link opens on what it names, as on the web: the satellite enabled and
    // tracked, its panel closed, as `track` follows alone.
    @MainActor
    func testOpensALink() {
        let app = launch(link: "/?tags=&sats=METOP-B&track=METOP-B&elements=Point,Label,Orbit")
        let stop = app.buttons["Stop tracking"].firstMatch
        XCTAssert(stop.waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["METOP-B"].exists)
        // The corner's, there while the panel is closed.
        stop.tap()
        XCTAssert(stop.waitForNonExistence(timeout: 5))
        XCTAssert(app.buttons["Home view"].exists)
    }

    // The Spacecraft tab's links are one row, which opens a menu of the five sites.
    @MainActor
    func testOpensTheLinksFromAMenu() {
        let app = search("METOP-C")
        app.buttons["Details of METOP-C"].tap()
        XCTAssert(app.navigationBars["METOP-C"].waitForExistence(timeout: 10))
        app.buttons["Spacecraft"].tap()
        let links = app.buttons["Links"]
        // Under a phone's half-height sheet, in a lazy list.
        for _ in 0..<3 where !links.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertEqual(links.value as? String, "5 sites")
        links.tap()
        for site in ["CelesTrak", "Satcat", "n2yo", "Heavens-Above", "KeepTrack"] {
            XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", site)).firstMatch.waitForExistence(timeout: 5), site)
        }
    }
}
