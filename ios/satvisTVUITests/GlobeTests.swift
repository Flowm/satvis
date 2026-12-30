import XCTest

nonisolated final class GlobeTests: SatvisTVTestCase {
    // On the globe the ring's sides step the clock and Play/Pause runs it, whatever has the
    // focus; Select held has the ring turn the globe, and the clock stays.
    @MainActor
    func testTheRemoteDrivesTheGlobe() {
        let app = launch(time: "2026-10-07T18:00:00Z")
        let clock = app.descendants(matching: .any)["Clock"].firstMatch
        XCTAssert(waitForLabel(clock, containing: "18:00:00"))
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.right, times: 2)
        XCTAssert(waitForLabel(clock, containing: "18:20:00"))
        press(.left)
        XCTAssert(waitForLabel(clock, containing: "18:10:00"))

        let hints = app.descendants(matching: .any)["Hints"].firstMatch
        XCUIRemote.shared.press(.select, forDuration: 1)
        XCTAssert(waitForLabel(hints, containing: "Ring to turn"))
        // The hold is no click, which would have opened the menu.
        XCTAssert(app.otherElements["Globe"].hasFocus)
        press(.right)
        XCTAssertFalse(waitForLabel(clock, containing: "18:20:00", timeout: 1))

        XCTAssert(clock.label.contains("Paused"))
        press(.playPause)
        let runs = XCTNSPredicateExpectation(predicate: NSPredicate(format: "NOT label CONTAINS 'Paused'"), object: clock)
        XCTAssertEqual(XCTWaiter.wait(for: [runs], timeout: 5), .completed)
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
        press(.playPause)
        XCTAssert(waitForLabel(clock, containing: "Paused"))
    }

    // A place picked under the reticle becomes a station with its card open, and is kept.
    @MainActor
    func testPlacesALocationOnTheGlobe() {
        let app = launch()
        openFromBar(app, "Locations")
        move(.down, to: app.buttons["Pick on the globe"])
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        XCTAssert(waitForLabel(app.descendants(matching: .any)["Hints"].firstMatch, containing: "Click to place the location"))
        // Until the globe has drawn a frame to find the ground in.
        let lookUp = app.buttons["Look up"]
        for _ in 0..<5 where !lookUp.exists {
            press(.select)
            _ = lookUp.waitForExistence(timeout: 3)
        }
        XCTAssert(waitForFocus(lookUp))
        press(.menu)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
        openFromBar(app, "Locations")
        XCTAssert(app.staticTexts["Saved"].waitForExistence(timeout: 5))
    }

    // Picking leaves the sky view, whose Select places nothing, and Back gives it up: the
    // next click on the globe selects.
    @MainActor
    func testBackEndsPickingALocation() {
        let app = launch(link: "/?scene=Sky&gs=48.1372,11.5756,Munich")
        openFromBar(app, "Locations")
        move(.down, to: app.buttons["Pick on the globe"])
        press(.select)
        let hints = app.descendants(matching: .any)["Hints"].firstMatch
        XCTAssert(waitForLabel(hints, containing: "Click to place the location"))
        XCTAssert(app.descendants(matching: .any)["Reticle"].waitForExistence(timeout: 5))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Locations"]) || waitForFocus(app.buttons["Explore"]))
        move(.left, to: app.buttons["Explore"])
        press(.select)
        XCTAssert(waitForLabel(hints, containing: "Click to select"))
    }

    // Look up stands at a linked location, on the terrain, which credits OpenStreetMap,
    // under the sky view's crosshair; Back brings the menu, and again the globe.
    @MainActor
    func testLooksUpFromALocation() {
        let app = launch(link: "/?gs=48.1372,11.5756,Munich")
        openFromBar(app, "Locations")
        move(.down, to: app.buttons["Munich"])
        press(.select)
        XCTAssert(waitForFocus(app.buttons["Look up"]))
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        let credit = app.staticTexts["© OpenStreetMap"]
        XCTAssert(credit.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["Reticle"].exists)
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
        press(.menu)
        press(.select)
        XCTAssert(app.descendants(matching: .any)["Reticle"].waitForExistence(timeout: 5))
    }
}
