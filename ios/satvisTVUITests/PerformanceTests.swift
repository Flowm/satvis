import XCTest

nonisolated final class PerformanceTests: SatvisTVTestCase {
    // The View panel switches the performance panel and its graph, which take no focus
    // from the globe, and a link opens them as on the iPhone.
    @MainActor
    func testShowsPerformance() {
        let app = launch(link: "/?fps=graph")
        let overlay = app.otherElements["Performance"]
        XCTAssert(overlay.waitForExistence(timeout: 10))
        XCTAssertEqual(overlay.value as? String, "Graph")
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        XCTAssert(overlay.exists)
        press(.menu)
        openFromBar(app, "View")
        move(.down, to: app.buttons["FPS graph"], atMost: 40)
        press(.select)
        XCTAssert(waitForValue(overlay, "Compact"))
        press(.up)
        press(.select)
        XCTAssert(overlay.waitForNonExistence(timeout: 5))
    }

    // A link opens the benchmark; Back during a run ends it with the panel open, and again
    // closes the panel.
    @MainActor
    func testRunsTheBenchmark() {
        let app = launch(link: "/?bench=true", opensOn: "Run")
        let run = app.buttons["Run"]
        press(.select)
        XCTAssert(waitForFocus(app.buttons["Cancel"]))
        press(.menu)
        XCTAssert(waitForFocus(run, timeout: 15))
        let status = app.staticTexts["Benchmark status"]
        XCTAssert(waitForLabel(status, containing: "Cancelled"))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["View"]))
        XCTAssertFalse(run.exists)
    }

    // The sweep ticked is the one that runs, still ticked once the globe has had the remote,
    // and its clock is not the remote's to stop.
    @MainActor
    func testRunsTheSweepChosen() {
        let app = launch(link: "/?bench=true", opensOn: "Run")
        press(.down)
        press(.right)
        XCTAssert(waitForFocus(app.buttons["Sweep"]))
        press(.select)
        let clocks = app.buttons["Faster clocks"]
        move(.down, to: clocks)
        press(.select)
        XCTAssert(waitForValue(clocks, "21 steps, On"))
        move(.up, to: app.buttons["Run"])
        press(.select)
        XCTAssert(waitForFocus(app.buttons["Cancel"]))
        XCTAssert(waitForLabel(app.staticTexts["Benchmark status"], containing: "of 21 ·", timeout: 30))
        press(.playPause)
        let clock = app.descendants(matching: .any)["Clock"].firstMatch
        XCTAssert(clock.exists)
        XCTAssertFalse(waitForLabel(clock, containing: "Paused", timeout: 2))
        // Past the sweep's rows, onto the bar's entry under them.
        press(.down, times: 12)
        move(.left, to: app.buttons["Explore"])
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Cancel"]))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Run"], timeout: 15))
        XCTAssertEqual(clocks.value as? String, "21 steps, On")
    }

    // Explore closes the benchmark's panel unless a run goes on, so Back comes to the bar.
    @MainActor
    func testExploresFromTheBenchmark() {
        let app = launch(link: "/?bench=true", opensOn: "Run")
        press(.down, times: 20)
        move(.left, to: app.buttons["Explore"])
        press(.select)
        XCTAssert(waitForFocus(app.otherElements["Globe"]))
        press(.menu)
        XCTAssert(waitForFocus(app.buttons["Explore"]))
        XCTAssertFalse(app.buttons["Run"].exists)
    }

    // A `bench=run` link measures the scenes it names, with the app's own report.
    @MainActor
    func testMeasuresTheSceneALinkNames() {
        let app = launch(link: "/?bench=run&benchscenes=default_view&fps=true", opensOn: "Cancel")
        XCTAssert(app.otherElements["Performance"].exists)
        XCTAssert(waitForLabel(app.staticTexts["Benchmark status"], containing: "Done", timeout: 60))
        let measured = app.buttons.matching(NSPredicate(format: "value MATCHES '[0-9.,]+, .*'"))
        XCTAssertEqual(measured.allElementsBoundByIndex.map(\.label), ["Default view"])
    }
}
