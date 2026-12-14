import XCTest

nonisolated final class GlobeTests: SatvisTestCase {
    // A link that names 2D opens on the map, which the Globe panel switches to 3D
    // and back; from the sky view, 2D leaves it for the map.
    @MainActor
    func testSwitchesTo2DAndBack() {
        let app = launch(link: "/?scene=2D&gs=48.1372,11.5756,Munich")
        openFromMenu(app, "Globe")
        let twoD = app.buttons["2D"]
        let threeD = app.buttons["3D"]
        XCTAssert(twoD.waitForExistence(timeout: 5))
        XCTAssert(twoD.isSelected)
        threeD.tap()
        XCTAssert(threeD.isSelected)
        XCTAssertFalse(twoD.isSelected)
        twoD.tap()
        XCTAssert(twoD.isSelected)

        app.buttons["Sky"].tap()
        let munich = app.buttons["Munich"]
        XCTAssert(munich.waitForExistence(timeout: 5))
        munich.tap()
        XCTAssert(app.buttons["Leave the sky view"].waitForExistence(timeout: 20))
        app.buttons["Globe"].tap()
        XCTAssert(app.staticTexts["Select a projection to leave sky view."].waitForExistence(timeout: 5))
        XCTAssertFalse(twoD.isSelected)
        twoD.tap()
        XCTAssert(app.buttons["Home view"].waitForExistence(timeout: 10))
        XCTAssert(twoD.isSelected)
    }

    // The terrain draws OpenStreetMap's data, so its name shows beside the clock
    // for five seconds, and opens the acknowledgements.
    @MainActor
    func testCreditsOpenStreetMapWhileTheTerrainIsDrawn() {
        let app = launch(link: "/?terrain=ReEarth")
        let credit = app.buttons["© OpenStreetMap"]
        XCTAssert(credit.waitForExistence(timeout: 30))
        credit.tap()
        XCTAssert(app.navigationBars["Acknowledgements"].waitForExistence(timeout: 5))
        XCTAssert(app.descendants(matching: .any)["OpenStreetMap"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        // Faded after five seconds; About keeps it.
        XCTAssert(credit.waitForNonExistence(timeout: 10))
    }

    // The Map panel ticks the star map a link names, and the Tycho map, which the
    // app lacks, as the Deep Star (1K) it draws instead.
    @MainActor
    func testChoosesTheStarMapALinkNames() {
        var app = XCUIApplication()
        for (link, ticked) in [("/?stars=DeepStar2K", "Deep Star (2K)"), ("/?stars=Tycho1K", "Deep Star (1K)")] {
            app = launch(link: link)
            openFromMenu(app, "Map")
            let choice = app.buttons[ticked]
            XCTAssert(choice.waitForExistence(timeout: 5), link)
            XCTAssert(choice.isSelected, link)
        }
        app.buttons["Deep Star (2K)"].tap()
        XCTAssert(app.buttons["Deep Star (2K)"].isSelected)
        XCTAssertFalse(app.buttons["Deep Star (1K)"].isSelected)
    }
}
