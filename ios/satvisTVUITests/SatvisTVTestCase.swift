import XCTest

/// Drives the app by the remote's buttons, all the simulator has of one: a swipe over the
/// touch surface needs an Apple TV (`docs/manual-checks.md`).
nonisolated class SatvisTVTestCase: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Launches as the iPhone's tests do (`SatvisTestCase`): no worker to answer, the fixed
    /// test catalog, and a link in place of the view an earlier run left. `button` is what the
    /// focus starts on.
    @MainActor
    func launch(link: String = "/", time: String? = nil, opensOn button: String = "Explore") -> XCUIApplication {
        let app = XCUIApplication()
        // Over what an earlier run left the ring at.
        app.launchArguments += ["-remoteRing", "zoom"]
        app.launchEnvironment["SATVIS_API"] = "http://127.0.0.1:9"
        app.launchEnvironment["SATVIS_TEST_CATALOG"] = "1"
        app.launchEnvironment["SATVIS_LINK"] = link
        app.launchEnvironment["SATVIS_TIME"] = time
        app.launch()
        XCTAssert(waitForFocus(app.buttons[button], timeout: 30), "The menu did not open on \(button)")
        return app
    }

    /// Whether `element` has the focus within `timeout` seconds.
    @MainActor
    func waitForFocus(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        // Not a predicate expectation, which looks once a second.
        let end = Date.now + timeout
        repeat {
            if element.exists, element.hasFocus {
                return true
            }
            RunLoop.current.run(until: .now + 0.1)
        } while .now < end
        return false
    }

    /// Whether `element`'s label contains `text` within `timeout` seconds.
    @MainActor
    func waitForLabel(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 5) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Whether `element`'s value is `value` within five seconds.
    @MainActor
    func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    @MainActor
    func press(_ button: XCUIRemote.Button, times: Int = 1) {
        for _ in 0..<times {
            XCUIRemote.shared.press(button)
        }
    }

    /// Presses `direction` until `element` has the focus.
    @MainActor
    func move(_ direction: XCUIRemote.Button, to element: XCUIElement, atMost: Int = 12, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<atMost where !waitForFocus(element, timeout: 0.6) {
            XCUIRemote.shared.press(direction)
        }
        XCTAssert(waitForFocus(element, timeout: 1), "\(element) did not take the focus", file: file, line: line)
    }

    /// Opens the menu bar's `entry` from Explore, where the focus is.
    @MainActor
    func openFromBar(_ app: XCUIApplication, _ entry: String, file: StaticString = #filePath, line: UInt = #line) {
        move(.right, to: app.buttons[entry], file: file, line: line)
        press(.select)
    }
}
