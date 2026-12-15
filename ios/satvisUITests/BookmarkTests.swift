import XCTest

nonisolated final class BookmarkTests: SatvisTestCase {
    // A link the app opens with is kept under Recent; saving it moves it to Saved,
    // under the name given, and it opens again from there after the default view.
    @MainActor
    func testSavesAndReopensABookmark() {
        let app = launch(link: "/?tags=&sats=METOP-B&elements=Point,Label")
        openFromMenu(app, "Bookmarks")
        XCTAssert(app.buttons["Recent (1)"].waitForExistence(timeout: 10))
        // The view is shared from here, the corner holding the ways back alone.
        XCTAssert(app.buttons["Share this view"].exists)
        XCTAssertFalse(app.buttons["Share"].exists)
        app.buttons["Save this view"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssert(name.waitForExistence(timeout: 10))
        // Over the name drawn from the scene.
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + "Mine\n")
        XCTAssert(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssert(app.buttons["Saved (1)"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Recent (1)"].exists)
        XCTAssert(app.buttons["Saved"].exists)

        let sheet = app.navigationBars["Bookmarks"]
        app.buttons["Default view"].tap()
        XCTAssert(sheet.waitForNonExistence(timeout: 5))
        openFromMenu(app, "Bookmarks")
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mine'")).firstMatch
        XCTAssert(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Default view"].isEnabled)
        XCTAssertFalse(card.isSelected)
        card.tap()
        XCTAssert(sheet.waitForNonExistence(timeout: 5))
        // On a phone the column stays folded over the scene the bookmark opened.
        if !isRoomy(app) {
            sleep(1)
            XCTAssertEqual(menuToggle(app).label, "Menu")
        }
        openFromMenu(app, "Bookmarks")
        XCTAssert(card.waitForExistence(timeout: 10))
        XCTAssert(card.isSelected)
        XCTAssert(app.buttons["Default view"].isEnabled)
    }

    // About opens from the menu, and opens a featured bookmark of its carousel, a
    // step on, as its card does.
    @MainActor
    func testOpensAFeaturedBookmarkFromAbout() {
        let app = launch()
        openFromMenu(app, "About")
        let sheet = app.navigationBars["About Satvis"]
        XCTAssert(sheet.waitForExistence(timeout: 5))
        let next = app.buttons["Next bookmark"].firstMatch
        XCTAssert(next.waitForExistence(timeout: 5))
        next.tap()
        let featured = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Follow the ISS'")).firstMatch
        XCTAssert(featured.waitForExistence(timeout: 5))
        featured.tap()
        XCTAssert(sheet.waitForNonExistence(timeout: 5))
    }
}
