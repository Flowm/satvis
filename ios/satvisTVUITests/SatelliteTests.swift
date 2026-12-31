import XCTest

nonisolated final class SatelliteTests: SatvisTVTestCase {
    // A group switches whole, and the count of what is shown follows; Clear all stays to
    // press, for a group still loading.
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
        move(.up, to: clear, atMost: 30)
        XCTAssertEqual(clear.value as? String, "0 shown")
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
        // Back goes to the groups first, where they were left.
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Satellites in Weather"]))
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

    // A card stays open as Clear all hides its satellite, which a pass replayed from it shows
    // again.
    @MainActor
    func testReplaysAPassOfAHiddenSatellite() {
        let app = launch(link: "/?tags=Weather&gs=48.1372,11.5756,Munich", time: "2026-10-07T18:00:00Z")
        openFromBar(app, "Satellites")
        move(.down, to: app.buttons["Search"])
        press(.select)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("metop-c")
        let found = app.buttons["METOP-C"]
        XCTAssert(found.waitForExistence(timeout: 10))
        move(.down, to: found)
        press(.select)
        XCTAssert(waitForFocus(app.buttons["Follow"], timeout: 10))
        // Down the card to the bar.
        press(.down, times: 12)
        move(.left, to: app.buttons["Satellites"])
        press(.select)
        let clear = app.buttons["Clear all"]
        move(.down, to: clear)
        press(.select)
        XCTAssert(waitForValue(clear, "0 shown"))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Satellites"]))
        move(.right, to: app.buttons["Faster"])
        let passes = app.buttons["Passes"]
        press(.up, times: 12)
        for _ in 0..<12 where !passes.hasFocus {
            press(app.buttons["Spacecraft"].hasFocus || app.buttons["Orbit"].hasFocus ? .right : .down)
        }
        XCTAssert(waitForFocus(passes))
        press(.select)
        let pass = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Munich'")).firstMatch
        XCTAssert(pass.waitForExistence(timeout: 20))
        move(.down, to: pass)
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.menu)
        openFromBar(app, "Satellites")
        XCTAssert(waitForValue(clear, "1 shown"))
    }

    // The search goes over every group, shown or not, and says where it found nothing.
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
        press(.menu)
        openFromBar(app, "Satellites")
        press(.select)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        app.typeText("zzzz")
        XCTAssert(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'zzzz'")).firstMatch.waitForExistence(timeout: 10))
    }
}
