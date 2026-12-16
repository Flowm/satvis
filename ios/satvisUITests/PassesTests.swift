import XCTest

nonisolated final class PassesTests: SatvisTestCase {
    /// A pass's row: its start, `MM-DD HH:mm:ss`, as a table's or a phone's.
    private let passRow = NSPredicate(format: "label MATCHES %@", ".*[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}.*")

    // A station's passes, as the web app's: a table where there is room, the satellites
    // in its first column, and Past switched on scrolls the list to the pass under way,
    // with the day's earlier passes above it.
    @MainActor
    func testScrollsAStationsPassesToNow() {
        let app = launch(link: "/?gs=48.1372,11.5756,Munich&tags=Weather", time: "2026-10-07T12:00:00Z")
        openFromMenu(app, "Locations")
        let station = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Munich'")).firstMatch
        XCTAssert(station.waitForExistence(timeout: 5))
        station.tap()
        openPassesTab(app)
        let rows = app.buttons.matching(passRow)
        XCTAssert(rows.firstMatch.waitForExistence(timeout: 30))
        if isRoomy(app) {
            // Satellite, In, Start, End: the table's columns, not a phone's two lines.
            XCTAssert(rows.firstMatch.label.matches(#"^[^,]+, [^,]+, \d{2}-\d{2} \d{2}:\d{2}:\d{2}, \d{2}:\d{2}:\d{2}, "#), rows.firstMatch.label)
        }
        // The switch is kept between launches.
        if app.switches["Past"].value as? String == "1" {
            flip(app, "Past")
            XCTAssert(waitForValue(app.switches["Past"], "0"))
        }
        flip(app, "Past")
        let ended = rows.matching(NSPredicate(format: "label CONTAINS 'ended'"))
        let current = rows.matching(NSPredicate(format: "NOT label CONTAINS 'ended'"))
        XCTAssert(waitForHittable(current, in: app), "The list stayed on the passes of a day ago")
        XCTAssert(waitForHittable(ended, in: app), "No earlier passes above the pass under way")
    }

    // A pass picked off a satellite's timeline strip scrolls its row into view, as the
    // web app's; over two stations the table names each pass's station first.
    @MainActor
    func testScrollsToAPassPickedOffTheStrip() {
        let app = search("METOP-C", link: "/?gs=48.1372,11.5756,Munich_-33.8688,151.2093,Sydney&tags=Weather", time: "2026-10-07T12:00:00Z")
        app.buttons["Details of METOP-C"].tap()
        XCTAssert(app.navigationBars["METOP-C"].waitForExistence(timeout: 10))
        openPassesTab(app)
        // The strip's passes, by their summaries: "12:05–12:17 UTC · 12 min · …".
        let blocks = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "[0-9]{2}:[0-9]{2}–[0-9]{2}:[0-9]{2} UTC.*"))
        XCTAssert(blocks.firstMatch.waitForExistence(timeout: 20))
        let rows = app.buttons.matching(passRow)
        // Below a phone's half-height sheet, the rows are not laid out until scrolled to.
        if isRoomy(app) {
            XCTAssert(rows.firstMatch.waitForExistence(timeout: 10))
            XCTAssert(rows.firstMatch.label.matches(#"^(Munich|Sydney), "#), rows.firstMatch.label)
        }
        guard let last = blocks.allElementsBoundByIndex.max(by: { $0.frame.minX < $1.frame.minX }) else {
            return XCTFail("No pass on the strip")
        }
        let picked = rows.matching(NSPredicate(format: "label CONTAINS %@", " \(last.label.prefix(5)):"))
        last.tap()
        XCTAssert(waitForHittable(picked, in: app), "The row of the pass picked at \(last.label.prefix(5)) is not in view")
    }

    /// Opens the panel's Passes tab, which the panel may have kept another tab of.
    @MainActor
    private func openPassesTab(_ app: XCUIApplication) {
        let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Passes'")).firstMatch
        XCTAssert(tab.waitForExistence(timeout: 10))
        tab.tap()
    }

    /// Whether any of `query` can be tapped within ten seconds. Only rows inside the
    /// window are asked: for one hanging off its edge, as an open Duo's list leaves
    /// one, XCTest fails the test rather than answer.
    @MainActor
    private func waitForHittable(_ query: XCUIElementQuery, in app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in query.allElementsBoundByIndex.contains { window.contains($0.frame) && $0.isHittable } }, object: nil)
        return XCTWaiter.wait(for: [shown], timeout: 10) == .completed
    }
}

extension String {
    /// Whether the regular expression `pattern` matches a part of it.
    fileprivate func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}
