import XCTest

nonisolated final class StationTests: SatvisTestCase {
    // Locations is a panel beside the menu, as on the web: a link's stations are
    // saved from it, dragged into place by their grips and removed by their
    // crosses, and a pick on the globe that is cancelled opens it again.
    @MainActor
    func testEditsLocationsInTheirPanel() {
        // Each launch starts with no saved stations (`TestCatalog.stationDefaults`).
        let app = launch(link: "/?gs=48.1372,11.5756,Testhausen_47.2692,11.4041,Probeburg")
        openFromMenu(app, "Locations")
        for _ in 0..<2 {
            let save = app.buttons["Save"].firstMatch
            XCTAssert(save.waitForExistence(timeout: 5))
            save.tap()
        }
        let names = { app.textFields.allElementsBoundByIndex.compactMap { $0.value as? String } }
        XCTAssert(app.textFields["Name"].waitForExistence(timeout: 5))
        XCTAssertLessThan(names().firstIndex(of: "Testhausen") ?? .max, names().firstIndex(of: "Probeburg") ?? .min)

        // Slowly, and held over the target: let go on arrival with every core busy,
        // the drag ended before the drop session saw the target, in 2 runs of 12.
        let grip = app.descendants(matching: .any)["Reorder Probeburg"]
        grip.press(forDuration: 1, thenDragTo: app.descendants(matching: .any)["Reorder Testhausen"], withVelocity: .slow, thenHoldForDuration: 1)
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (names().firstIndex(of: "Probeburg") ?? .max) < (names().firstIndex(of: "Testhausen") ?? .min) },
            object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed, "Probeburg was not dragged above Testhausen")

        app.buttons["Remove Testhausen"].tap()
        app.buttons["Remove Probeburg"].tap()
        XCTAssert(app.buttons["Remove Probeburg"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(names().contains("Testhausen"))

        app.buttons["Pick on globe"].tap()
        XCTAssert(app.staticTexts["Tap the globe to place a ground station"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Pick on globe"].exists)
        app.buttons["Cancel"].tap()
        XCTAssert(app.buttons["Pick on globe"].waitForExistence(timeout: 5))
    }

    // A finger held on the globe opens its menu, as a right click does on the web,
    // and leaves the open panel open: Add places a station and opens its panel, and
    // the menu held on its pin removes it.
    @MainActor
    func testPlacesAndRemovesAStationFromTheGlobe() {
        let app = launch()
        openFromMenu(app, "Components")
        let panel = app.descendants(matching: .any)["Orbit track"]
        XCTAssert(panel.waitForExistence(timeout: 5))
        // On the globe, right of its middle and below the panel, which reaches 534 pt
        // down a 402 × 874 phone. On the window, for an iPhone Duo opened.
        let spot = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
        let add = app.buttons["Add ground station here"]
        // Until the globe has drawn a frame to find the ground in. Just past the
        // hold: lifted at 0.6 s, SwiftUI still reports a tap, which closed the panel;
        // at 1 s it reports none.
        for _ in 0..<3 where !add.exists {
            spot.press(forDuration: 0.6)
            _ = add.waitForExistence(timeout: 5)
        }
        XCTAssert(add.exists)
        XCTAssert(panel.exists, "The hold closed the panel as a tap would")
        add.tap()
        // The station's panel, which a station a user added has a bell in.
        let bell = app.buttons["Notify for upcoming passes"]
        XCTAssert(bell.waitForExistence(timeout: 5))
        // The station's own, not the panel's: a phone's sheet covers the pin.
        app.navigationBars.buttons["Close"].firstMatch.tap()
        XCTAssert(bell.waitForNonExistence(timeout: 5))

        spot.press(forDuration: 1)
        let remove = app.buttons["Remove ground station"]
        XCTAssert(remove.waitForExistence(timeout: 5))
        XCTAssertFalse(add.exists)
        remove.tap()
        // No pin there now: the ground's menu again.
        XCTAssert(remove.waitForNonExistence(timeout: 5))
        spot.press(forDuration: 1)
        XCTAssert(add.waitForExistence(timeout: 5))

        // A tap elsewhere closes it, and the next tap on the globe is a tap again,
        // which closes the panel: SwiftUI gives every touch the same id, which had
        // kept the first hold for good.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
        XCTAssert(add.waitForNonExistence(timeout: 5))
        if !panel.exists {
            openFromMenu(app, "Components")
            XCTAssert(panel.waitForExistence(timeout: 5))
        }
        spot.tap()
        XCTAssert(panel.waitForNonExistence(timeout: 5))
    }

    // The 2D map finds its ground apart from the globe's.
    @MainActor
    func testAddsAStationFromTheMap() {
        let app = launch(link: "/?scene=2D")
        let spot = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let add = app.buttons["Add ground station here"]
        for _ in 0..<3 where !add.exists {
            spot.press(forDuration: 1)
            _ = add.waitForExistence(timeout: 5)
        }
        add.tap()
        XCTAssert(app.buttons["Notify for upcoming passes"].waitForExistence(timeout: 5))
    }
}
