import XCTest

nonisolated final class ClockTests: SatvisTestCase {
    // Paused, the clock falls behind the present, and the deck offers the way back
    // without anything else being touched.
    @MainActor
    func testOffersBackToNowOncePaused() {
        let app = launch()
        let stamp = app.buttons.matching(NSPredicate(format: "label CONTAINS 'UTC'")).firstMatch
        XCTAssert(stamp.waitForExistence(timeout: 30))
        // Folded at launch on a touch screen, an iPad's too; a Mac's opens.
        XCTAssertFalse(app.buttons["Pause"].exists)
        stamp.tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Back to now"].exists)
        app.buttons["Pause"].tap()
        // A minute off the present (`SimulationClock.presentTolerance`) and a tick.
        XCTAssert(app.buttons["Back to now"].waitForExistence(timeout: 75))
    }

    // UTC on a 24-hour clock, in a locale whose own clock has 12 hours.
    @MainActor
    func testReadsUTCOnA24HourClock() {
        let app = launch(arguments: ["-AppleLocale", "en_US", "-AppleLanguages", "(en)"], time: "2026-10-04T19:22:00Z")
        let stamp = app.buttons.matching(NSPredicate(format: "label CONTAINS 'UTC'")).firstMatch
        XCTAssert(stamp.waitForExistence(timeout: 30))
        XCTAssert(stamp.label.contains("19:22"), "The clock read \(stamp.label)")
        XCTAssert(stamp.label.contains("Sun, Oct 04 UTC"), "The clock read \(stamp.label)")
    }
}
