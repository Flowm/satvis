import XCTest

nonisolated final class AboutTests: SatvisTestCase {
    // Without the terrain no source wants its name over the map: the credits are
    // About's.
    @MainActor
    func testKeepsTheCreditsInAbout() {
        let app = launch()
        XCTAssert(menuToggle(app).waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["© OpenStreetMap"].exists)
        openFromMenu(app, "About")
        XCTAssert(app.navigationBars["About Satvis"].waitForExistence(timeout: 5))
        // At the foot of a lazy list, which has no rows off screen.
        let sharing = app.switches["Share usage data"]
        for _ in 0..<6 where !sharing.exists {
            app.windows.firstMatch.swipeUp()
        }
        XCTAssert(sharing.exists)
        app.buttons["Acknowledgements"].tap()
        XCTAssert(app.descendants(matching: .any)["Imagery courtesy Natural Earth"].waitForExistence(timeout: 5))
    }
}
