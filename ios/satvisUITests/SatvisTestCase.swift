import XCTest

nonisolated class SatvisTestCase: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Whether the app has an iPad's width, where the menu column opens from the
    /// start and never folds: an iPhone Duo opened has it too, and is no `.pad`.
    @MainActor
    func isRoomy(_ app: XCUIApplication) -> Bool {
        app.windows.firstMatch.horizontalSizeClass == .regular
    }

    /// The menu column's toggle, named for what a tap on it does: "Menu" folded,
    /// "Close menu" open.
    @MainActor
    func menuToggle(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN {'Menu', 'Close menu'}")).firstMatch
    }

    /// Flips a panel's switch by the switch itself: a tap in the middle of the row
    /// lands on its name, which does not.
    @MainActor
    func flip(_ app: XCUIApplication, _ name: String) {
        let row = app.switches[name]
        XCTAssert(row.waitForExistence(timeout: 5))
        let control = row.switches.firstMatch
        (control.exists ? control : row).tap()
    }

    /// The button `label` of the sheet's or card's toolbar: in its navigation bar, or
    /// on a closed Duo's short screen in a column beside the sheet, where only the
    /// panel's own Close, an `xmark`, has the name too.
    @MainActor
    func toolbarButton(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let inBar = app.navigationBars.buttons[label].firstMatch
        return inBar.exists ? inBar : app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'xmark'", label)).firstMatch
    }

    /// Whether `element`'s value is `value` within five seconds.
    @MainActor
    func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    /// Unfolds the menu column, unless it is open already, as on an iPad.
    @MainActor
    func openMenu(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = menuToggle(app)
        XCTAssert(toggle.waitForExistence(timeout: 30), file: file, line: line)
        if toggle.label == "Menu" {
            toggle.tap()
            // Its rows take no taps while they fade in, and one reaches the globe.
            sleep(1)
        }
    }

    /// Unfolds the menu column and taps its entry `entry`.
    @MainActor
    func openFromMenu(_ app: XCUIApplication, _ entry: String, file: StaticString = #filePath, line: UInt = #line) {
        openMenu(app, file: file, line: line)
        app.buttons[entry].tap()
    }

    /// Launches with no worker to answer, on the app's fixed test catalog
    /// (`TestCatalog`), on a link: by default the plain site, rather than the view
    /// an earlier run left. `time` (ISO 8601) stops the clock there.
    @MainActor
    func launch(link: String = "/", arguments: [String] = [], time: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launchEnvironment["SATVIS_API"] = "http://127.0.0.1:9"
        app.launchEnvironment["SATVIS_TEST_CATALOG"] = "1"
        app.launchEnvironment["SATVIS_LINK"] = link
        app.launchEnvironment["SATVIS_TIME"] = time
        app.launch()
        return app
    }

    /// Whether `element`'s label starts with `prefix` within `timeout` seconds.
    @MainActor
    func waitForLabel(_ element: XCUIElement, _ prefix: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", prefix), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Launches on `link` and searches the satellite browser for `text`, waiting for the
    /// button `finding`, by default a satellite of that name.
    @MainActor
    func search(_ text: String, finding: String? = nil, link: String = "/", time: String? = nil) -> XCUIApplication {
        let app = launch(link: link, time: time)

        openFromMenu(app, "Satellites")
        let search = app.searchFields["Search satellites"]
        // A sheet on a phone, a panel with no bar where there is room.
        XCTAssert((isRoomy(app) ? search : app.navigationBars["Satellites"]).waitForExistence(timeout: 10))
        // An iPhone Duo closed keeps the field in a Search button at the foot.
        if !search.exists {
            app.buttons["Search"].tap()
        }
        XCTAssert(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(text)
        XCTAssert(app.buttons[finding ?? text].waitForExistence(timeout: 10))
        return app
    }
}
