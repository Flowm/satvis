import XCTest

nonisolated final class CustomSatelliteTests: SatvisTestCase {
    private static let line1 = "1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992"
    private static let line2 = "2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658"

    // A pasted TLE joins the catalog under the Custom tag and opens its panel, with
    // its element set on the Orbit tab; one that does not parse says why; and the
    // dialog's list removes it again, tag and all. Each launch keeps them in a file
    // of its own (`TestCatalog.customSatelliteStorage`).
    @MainActor
    func testAddsAndRemovesACustomSatellite() {
        let app = launch()
        openCustomSatellites(app)
        paste(app, "MY ISS\n\(Self.line1)\n\(Self.line2)")
        let add = app.buttons["Add to the globe"]
        XCTAssert(waitForEnabled(add))
        add.tap()

        XCTAssert(app.navigationBars["MY ISS"].waitForExistence(timeout: 10))
        // The card opens on the tab chosen last, by an earlier test too.
        app.buttons["Orbit"].tap()
        // Any element: on an iPad's card, the row reads as the text.
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", Self.line1)).firstMatch
        // Under a phone's half-height sheet, in a lazy list, and under the old epoch's
        // warning.
        for _ in 0..<5 where !lines.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssert(lines.exists)
        app.navigationBars.buttons["Close"].firstMatch.tap()
        XCTAssert(app.navigationBars["MY ISS"].waitForNonExistence(timeout: 5))

        openFromMenu(app, "Satellites")
        let tag = app.staticTexts["Custom"].firstMatch
        XCTAssert(tag.waitForExistence(timeout: 10))
        tag.tap()
        XCTAssert(app.buttons["Details of MY ISS"].waitForExistence(timeout: 10))

        openCustomSatellites(app, browserOpen: true)
        paste(app, "hello")
        XCTAssert(app.staticTexts["Skipping malformed TLE block at line 1: expected name + 2 TLE lines"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["No element set found: paste a TLE, or an OMM as JSON, CSV, XML or KVN"].exists)
        XCTAssertFalse(add.isEnabled)

        let remove = app.buttons["Remove MY ISS"]
        XCTAssert(remove.exists)
        remove.tap()
        XCTAssert(remove.waitForNonExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssert(app.navigationBars["Custom satellites"].waitForNonExistence(timeout: 5))

        if !app.searchFields["Search satellites"].exists {
            openFromMenu(app, "Satellites")
        }
        XCTAssert(app.staticTexts["Active"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Custom"].exists)
    }

    /// Opens the custom satellites dialog from the browser's foot, opening the
    /// browser first unless it is.
    @MainActor
    private func openCustomSatellites(_ app: XCUIApplication, browserOpen: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        if !browserOpen {
            openFromMenu(app, "Satellites", file: file, line: line)
        }
        let button = app.buttons["Add a custom satellite"]
        XCTAssert(button.waitForExistence(timeout: 10), file: file, line: line)
        button.tap()
        XCTAssert(app.navigationBars["Custom satellites"].waitForExistence(timeout: 5), file: file, line: line)
    }

    /// Replaces the dialog's text with `text`.
    @MainActor
    private func paste(_ app: XCUIApplication, _ text: String) {
        let editor = app.textViews["Element sets"]
        XCTAssert(editor.waitForExistence(timeout: 5))
        editor.tap()
        if let old = editor.value as? String, !old.isEmpty {
            editor.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        editor.typeText(text)
    }

    /// Whether `element` is enabled within ten seconds: Add waits for every group to
    /// load, and for the text on screen to be read.
    @MainActor
    private func waitForEnabled(_ element: XCUIElement) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 10) == .completed
    }
}
