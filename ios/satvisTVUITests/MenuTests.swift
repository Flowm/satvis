import XCTest

nonisolated final class MenuTests: SatvisTVTestCase {
    // Each entry opens its panel with the focus in it, Back closes it onto the entry, and
    // Back with nothing left open leaves the app, as App Review asks.
    @MainActor
    func testBackClosesEachPanelAndThenLeavesTheApp() {
        let app = launch()
        let panels = [
            ("Scenes", "Weather satellites"), ("Satellites", "Search"), ("Locations", "Use my location"), ("View", "Home view"), ("About", "satvis.space"),
        ]
        for (entry, first) in panels {
            openFromBar(app, entry)
            XCTAssert(waitForFocus(app.buttons[first]), "\(entry) did not open on \(first)")
            press(.menu)
            XCTAssert(waitForFocus(app.buttons[entry]), "Back from \(entry) left the focus elsewhere")
            XCTAssertFalse(app.buttons[first].exists)
        }
        press(.menu)
        XCTAssert(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
    }

    // A scene opens on the globe, which has the remote.
    @MainActor
    func testOpensAScene() {
        let app = launch()
        openFromBar(app, "Scenes")
        XCTAssert(waitForFocus(app.buttons["Weather satellites"]))
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
    }

    // There is no browser on an Apple TV, so a link comes up as a code to scan.
    @MainActor
    func testShowsALinkAsACode() {
        let app = launch()
        openFromBar(app, "About")
        XCTAssert(waitForFocus(app.buttons["satvis.space"]))
        press(.select)
        XCTAssert(app.descendants(matching: .any)["Scan to open on your phone, https://satvis.space/"].waitForExistence(timeout: 5))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["satvis.space"]))
    }

    // What the satellites show and the projection are ticked as they are switched.
    @MainActor
    func testSwitchesTheView() {
        let app = launch()
        openFromBar(app, "View")
        let orbit = app.buttons["Orbit"]
        move(.down, to: orbit)
        XCTAssertEqual(orbit.value as? String, "Off")
        press(.select)
        XCTAssert(waitForValue(orbit, "On"))
        let flat = app.buttons["Flat map"]
        move(.down, to: flat)
        press(.select)
        XCTAssert(waitForValue(flat, "On"))
        XCTAssertEqual(app.buttons["Globe"].value as? String, "Off")
    }
}
