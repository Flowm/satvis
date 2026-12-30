import XCTest

nonisolated final class SatelliteTests: SatvisTVTestCase {
    // A group switches whole, and the count of what is shown follows.
    @MainActor
    func testSwitchesAGroup() {
        let app = launch(link: "/?tags=Weather")
        openFromBar(app, "Satellites")
        let weather = app.buttons["Weather"]
        move(.down, to: weather, atMost: 30)
        XCTAssertEqual(weather.value as? String, "74, On")
        press(.select)
        XCTAssert(waitForValue(weather, "74, Off"))
        let clear = app.buttons["Clear all"]
        // Disabled with nothing shown, so the focus passes it by for Search.
        move(.up, to: app.buttons["Search"], atMost: 30)
        XCTAssertEqual(clear.value as? String, "0 shown")
        XCTAssertFalse(clear.isEnabled)
    }

    // A satellite opened from its group shows its card, is followed from it, and Back
    // closes the card onto the bar.
    @MainActor
    func testOpensASatelliteFromItsGroup() {
        let app = launch(link: "/?tags=Weather")
        openFromBar(app, "Satellites")
        move(.down, to: app.buttons["Weather"], atMost: 30)
        press(.right)
        XCTAssert(waitForFocus(app.buttons["Satellites in Weather"]))
        press(.select)
        XCTAssert(waitForFocus(app.buttons["All groups"]))
        // Back goes to the groups first.
        press(.menu)
        XCTAssert(app.buttons["Search"].waitForExistence(timeout: 5))
        move(.down, to: app.buttons["Weather"], atMost: 30)
        press(.right)
        press(.select)
        XCTAssert(waitForFocus(app.buttons["All groups"]))
        press(.down)
        press(.select)
        let follow = app.buttons["Follow"]
        XCTAssert(waitForFocus(follow))
        press(.select)
        XCTAssert(app.buttons["Stop following"].waitForExistence(timeout: 5))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
        XCTAssertFalse(app.buttons["Stop following"].exists)
    }

    // The search goes over every group, shown or not.
    @MainActor
    func testFindsASatellite() {
        let app = launch(link: "/?tags=Weather")
        openFromBar(app, "Satellites")
        XCTAssert(waitForFocus(app.buttons["Search"]))
        press(.select)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("metop-c")
        let found = app.buttons["METOP-C"]
        XCTAssert(found.waitForExistence(timeout: 10))
        move(.down, to: found)
        press(.select)
        XCTAssert(waitForFocus(app.buttons["Follow"], timeout: 10))
    }
}
