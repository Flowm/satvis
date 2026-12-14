import XCTest

nonisolated final class PerformanceTests: SatvisTestCase {
    // The web app's `fps=graph` shows the performance panel with its graph, which
    // a tap folds away; the Graphics panel's FPS switches it off.
    @MainActor
    func testShowsPerformanceFromALink() {
        let app = launch(link: "/?fps=graph")
        let overlay = app.descendants(matching: .any)["Performance"]
        XCTAssert(overlay.waitForExistence(timeout: 30))
        XCTAssertEqual(overlay.value as? String, "Graph")
        overlay.tap()
        XCTAssertEqual(overlay.value as? String, "Compact")
        openFromMenu(app, "Graphics")
        flip(app, "FPS")
        XCTAssert(overlay.waitForNonExistence(timeout: 5))
    }

    // The web app's `bench=true` opens the benchmark panel; Close puts it away,
    // and the Graphics panel brings it back, closing with the menu, which the
    // benchmark's panel stood over.
    @MainActor
    func testOpensTheBenchmarkFromALink() {
        let app = launch(link: "/?bench=true")
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Run '")).firstMatch
        XCTAssert(start.waitForExistence(timeout: 30))
        app.buttons["Close"].firstMatch.tap()
        XCTAssert(start.waitForNonExistence(timeout: 5))
        openFromMenu(app, "Graphics")
        flip(app, "Benchmark")
        XCTAssert(start.waitForExistence(timeout: 5))
        XCTAssert(app.switches["Benchmark"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(menuToggle(app).label, "Menu")
    }

    // `bench=run` runs the scenes it names at once and leaves the panel open on the
    // results; the performance panel stays up through the run.
    @MainActor
    func testRunsTheBenchmarkFromALink() {
        let app = launch(link: "/?bench=run&benchscenes=default_view&fps=true")
        XCTAssert(app.buttons["Cancel"].waitForExistence(timeout: 30))
        XCTAssert(app.descendants(matching: .any)["Performance"].exists)
        XCTAssert(app.buttons["Run 1 scene"].waitForExistence(timeout: 120))
        XCTAssertEqual(app.staticTexts["Benchmark status"].label, "Done")
    }

    // As the web app's panel: the scenes ticked run alone, and a measured row
    // opens in place for the rest of its figures.
    @MainActor
    func testRunsTheTickedScenesAndOpensARow() {
        let app = launch(link: "/?bench=true")
        let all = app.switches["checkbox All scenes"]
        XCTAssert(all.waitForExistence(timeout: 30))
        // XCTest can see the switch before the panel has a tappable frame.
        XCTAssert(all.wait(for: \.isHittable, toEqual: true, timeout: 5))
        all.tap()
        let none = app.buttons["Run 0 scenes"]
        XCTAssert(none.waitForExistence(timeout: 5))
        XCTAssertFalse(none.isEnabled)
        app.switches["checkbox default_view"].tap()
        app.buttons["Run 1 scene"].tap()
        let status = app.staticTexts["Benchmark status"]
        XCTAssert(status.waitForExistence(timeout: 5))
        XCTAssert(waitForLabel(status, "Done", timeout: 120), status.label)
        app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' satellites'")).firstMatch.tap()
        XCTAssert(app.descendants(matching: .any)["Scene details"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["total CPU"].exists)
    }

    // A sweep from the panel's settings, its steps and drift tables after it.
    @MainActor
    func testRunsASweep() {
        let app = launch(link: "/?bench=true&elements=Point")
        let sweep = app.buttons["Sweep"]
        XCTAssert(sweep.waitForExistence(timeout: 30))
        sweep.tap()
        let counts = app.textFields["Counts"]
        counts.tap()
        // Return puts the keyboard away, which would cover the button.
        counts.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + "0, 50\n")
        // Two counts, and the first again at the end.
        let run = app.buttons["Run 3 steps"]
        XCTAssert(run.waitForExistence(timeout: 5))
        run.tap()
        XCTAssert(app.buttons["Cancel"].waitForExistence(timeout: 10))
        let status = app.staticTexts["Benchmark status"]
        // Without a drift: the steps differ by under the millisecond it needs.
        XCTAssert(waitForLabel(status, "Done", timeout: 120), status.label)
        XCTAssert(app.staticTexts["Steps"].exists)
        XCTAssert(app.staticTexts["Drift: the first step again at the end"].exists)
    }
}
