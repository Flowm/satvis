import XCTest
import notify

nonisolated final class UndoTests: SatvisTestCase {
    // Each change to the view is a step back, as the web app's Back takes it: Shake
    // to Undo names the step, switches the projection back, and then again.
    @MainActor
    func testShakeUndoesAndRedoesAViewChange() {
        let app = launch()
        openFromMenu(app, "Globe")
        let twoD = app.buttons["2D"]
        let threeD = app.buttons["3D"]
        XCTAssert(twoD.waitForExistence(timeout: 5))
        XCTAssert(threeD.isSelected)
        twoD.tap()
        XCTAssert(twoD.isSelected)

        shake()
        let undo = app.alerts["Undo 2D Map"].buttons["Undo"]
        XCTAssert(undo.waitForExistence(timeout: 5))
        undo.tap()
        dismissGestureTip(app)
        XCTAssert(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssert(waitForSelected(threeD))

        shake()
        let redo = app.alerts["Redo 2D Map"].buttons["Redo"]
        XCTAssert(redo.waitForExistence(timeout: 5))
        redo.tap()
        XCTAssert(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssert(waitForSelected(twoD))
    }

    /// The simulator's Device > Shake. Its keys would be ⌘Z, but it hands them only
    /// to the first launch after it boots.
    private func shake() {
        notify_post("com.apple.UIKit.SimulatorShake")
    }

    /// The system's tip on undoing with three fingers, which only a simulator's
    /// first undo by shaking shows, and which holds the undo until it is dismissed:
    /// an alert on an iPhone, a sheet of pages on an iPad.
    @MainActor
    private func dismissGestureTip(_ app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label IN %@", ["OK", "Continue"])).firstMatch
        guard button.waitForExistence(timeout: 3) else {
            return
        }
        for _ in 0..<4 where button.exists {
            button.tap()
            if button.waitForNonExistence(timeout: 2) {
                return
            }
        }
    }

    /// Whether `element` is selected within five seconds: a step opens as a link does.
    @MainActor
    private func waitForSelected(_ element: XCUIElement) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }
}
