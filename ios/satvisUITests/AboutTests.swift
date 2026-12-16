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
        // Under the name, as a Mac's About panel has it: "Version 2.2 (73)".
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*Version [0-9.]+ \\([0-9]+\\).*")).firstMatch.exists)
        // At the foot of a lazy list, which has no rows off screen.
        let acknowledgements = app.buttons["Acknowledgements"]
        for _ in 0..<6 where !acknowledgements.exists {
            app.windows.firstMatch.swipeUp()
        }
        XCTAssert(app.switches["Share usage data"].exists)
        acknowledgements.tap()
        XCTAssert(app.descendants(matching: .any)["Imagery courtesy Natural Earth"].waitForExistence(timeout: 5))
    }
}
