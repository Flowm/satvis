import XCTest

nonisolated final class MenuTests: SatvisTestCase {
    // The Graphics panel's Hide UI hides the menu column, the clock deck and the
    // corner's buttons, as the web app's does, and the corner's Show UI, there
    // alone while they are hidden, brings them back with the panel closed.
    @MainActor
    func testHidesTheUI() {
        let app = launch()
        XCTAssert(app.buttons["Home view"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Show UI"].exists)
        openFromMenu(app, "Graphics")
        app.buttons["Hide UI"].tap()
        let show = app.buttons["Show UI"]
        XCTAssert(show.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Home view"].exists)
        XCTAssertFalse(app.buttons["Hide UI"].exists)
        XCTAssertFalse(menuToggle(app).exists)
        // The clock deck's time, which is a button.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'UTC'")).firstMatch.exists)
        show.tap()
        XCTAssert(app.buttons["Home view"].waitForExistence(timeout: 5))
        XCTAssert(menuToggle(app).exists)
        XCTAssertFalse(show.exists)
        XCTAssertFalse(app.buttons["Hide UI"].exists)
    }

    // The web app's menu column unfolds from the menu button, folded on a phone
    // and open from the start on an iPad, and the menus among it open.
    @MainActor
    func testOpensTheToolsFromTheMenu() {
        let app = launch()
        let toggle = menuToggle(app)
        XCTAssert(toggle.waitForExistence(timeout: 30))
        if isRoomy(app) {
            XCTAssertEqual(toggle.label, "Close menu")
        } else {
            XCTAssertFalse(app.buttons["Map"].exists)
            toggle.tap()
        }
        for entry in ["Bookmarks", "Satellites", "Components", "Map", "Locations", "Globe", "Sky", "Graphics", "About"] {
            XCTAssert(app.buttons[entry].waitForExistence(timeout: 5), "No \(entry) in the menu")
        }
        app.buttons["Components"].tap()
        XCTAssert(app.descendants(matching: .any)["Orbit track"].waitForExistence(timeout: 5))
    }

    // A tap on the globe puts the menu back as it starts, as on the web: the panel
    // closed, and on a phone the column folded.
    @MainActor
    func testClosesTheMenuOnATapOnTheGlobe() {
        let app = launch()
        openFromMenu(app, "Components")
        let panel = app.descendants(matching: .any)["Orbit track"]
        XCTAssert(panel.waitForExistence(timeout: 5))
        // Right of the globe's middle, clear of the menu and its panel, the buttons
        // and the clock, on an iPhone Duo's short cover display too. On the window:
        // an iPhone Duo opened sends the app's own gestures to its dark cover.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.62)).tap()
        XCTAssert(panel.waitForNonExistence(timeout: 5))
        XCTAssertEqual(menuToggle(app).label, isRoomy(app) ? "Close menu" : "Menu")
    }

    // A sheet opened from the menu column and closed again leaves the column as it
    // was: on a phone it folds under the sheet and unfolds as the sheet goes.
    @MainActor
    func testReopensTheMenuAfterASheet() throws {
        let app = launch()
        try XCTSkipIf(isRoomy(app), "A regular width's column never folds")
        openMenu(app)
        for entry in ["Satellites", "Bookmarks"] {
            app.buttons[entry].tap()
            let done = app.buttons["Done"]
            XCTAssert(done.waitForExistence(timeout: 10), "No \(entry) sheet")
            done.tap()
            XCTAssert(done.waitForNonExistence(timeout: 5))
            XCTAssert(app.buttons[entry].waitForExistence(timeout: 5), "The menu stayed folded after \(entry)")
            XCTAssertEqual(menuToggle(app).label, "Close menu")
        }
    }

    // At the largest text the menu column is taller than a phone: its entries
    // scroll under the toggle, and the last of them is still reached.
    @MainActor
    func testScrollsTheMenuAtTheLargestText() {
        let app = launch(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openMenu(app)
        let about = app.buttons["About"]
        // Dragged from inside the column, under the toggle, whichever entries are there.
        let toggle = menuToggle(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<4 where !(about.exists && about.isHittable) {
            toggle.withOffset(CGVector(dx: 0, dy: 400)).press(forDuration: 0.05, thenDragTo: toggle.withOffset(CGVector(dx: 0, dy: 100)))
        }
        XCTAssert(about.isHittable)
        about.tap()
        XCTAssert(app.navigationBars["About Satvis"].waitForExistence(timeout: 10))
    }

    // On a phone a menu entry's sheet takes the place of a satellite's: SwiftUI
    // presents one sheet at a time, and the entry opened nothing.
    @MainActor
    func testOpensASheetOverASatellitesSheet() throws {
        let app = search("METOP-C")
        try XCTSkipIf(isRoomy(app), "A regular width's satellite panel is a card")
        app.buttons["Details of METOP-C"].tap()
        XCTAssert(app.navigationBars["METOP-C"].waitForExistence(timeout: 10))
        openFromMenu(app, "Bookmarks")
        XCTAssert(app.navigationBars["Bookmarks"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["METOP-C"].exists)
    }
}
