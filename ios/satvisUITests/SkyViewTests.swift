import CoreLocation
import XCTest

nonisolated final class SkyViewTests: SatvisTestCase {
    // My location stands where the device is, kept as "Geolocation", first in the
    // list, and Back to the globe leaves the sky view again.
    @MainActor
    func testLooksUpFromWhereTheDeviceIs() {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 47.2692, longitude: 11.4041))
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        let launched = launch(link: "/?gs=48.1372,11.5756,Munich")
        openFromMenu(launched, "Sky")
        let here = launched.buttons["My location"]
        XCTAssert(here.waitForExistence(timeout: 5))
        here.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 10) {
            allow.tap()
        }
        XCTAssert(launched.buttons["Leave the sky view"].waitForExistence(timeout: 20))
        XCTAssert(here.isSelected)
        // Touches soon after the location prompt are lost on the iOS 27 simulator,
        // sometimes more than one: up to three tries.
        let back = launched.buttons["Back to the globe"]
        for _ in 0..<3 where !launched.buttons["Home view"].exists {
            if back.exists {
                back.tap()
            }
            _ = launched.buttons["Home view"].waitForExistence(timeout: 5)
        }
        XCTAssert(launched.buttons["Home view"].exists)
        // Kept first in the list, as on the web.
        launched.buttons["Locations"].tap()
        let first = launched.textFields.firstMatch
        XCTAssert(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, "Geolocation")
    }

    // A location's row in the Sky panel stands there, marked, without the device's
    // position, on the terrain, which credits OpenStreetMap; Back to the globe leaves.
    @MainActor
    func testLooksUpFromALocation() {
        let app = launch(link: "/?gs=48.1372,11.5756,Munich")
        openFromMenu(app, "Sky")
        let munich = app.buttons["Munich"]
        XCTAssert(munich.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Back to the globe"].exists)
        munich.tap()
        XCTAssert(app.buttons["© OpenStreetMap"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Leave the sky view"].waitForExistence(timeout: 20))
        XCTAssert(munich.isSelected)
        XCTAssertFalse(app.buttons["My location"].isSelected)
        app.buttons["Back to the globe"].tap()
        XCTAssert(app.buttons["Home view"].waitForExistence(timeout: 10))
        XCTAssertFalse(munich.isSelected)
    }

    // The sky view holds the camera, keeping a link's camera mode for the globe,
    // and the Globe panel's projection takes the view back there.
    @MainActor
    func testReturnsToTheGlobeFromTheGlobePanel() {
        let app = launch(link: "/?gs=48.1372,11.5756,Munich&scene=Sky&camera=Inertial")
        openFromMenu(app, "Globe")
        let projection = app.buttons["3D"]
        XCTAssert(projection.waitForExistence(timeout: 5))
        XCTAssertFalse(projection.isSelected)
        let note = app.staticTexts["Select a projection to leave sky view."]
        XCTAssert(note.exists)
        // A disabled picker's segments read as enabled; the control does not.
        let camera = app.segmentedControls.element(boundBy: 1)
        let inertial = camera.buttons["Inertial"]
        XCTAssert(inertial.isSelected)
        XCTAssertFalse(camera.isEnabled)
        projection.tap()
        XCTAssert(app.buttons["Home view"].waitForExistence(timeout: 10))
        XCTAssert(projection.isSelected)
        XCTAssertFalse(note.exists)
        XCTAssert(camera.isEnabled && inertial.isSelected)
        app.buttons["Fixed"].tap()
        XCTAssert(app.buttons["Fixed"].isSelected)
    }

    // The test catalog carries METEOSAT-11 in Weather. The manual check's Active group is absent.
    @MainActor
    func testLooksUpFromTheLinkedObserver() {
        let app = launch(
            link: "/?scene=Sky&gs=46.5935,7.9091,Lauterbrunnen&terrain=ReEarth&layers=VersaTiles&stars=DeepStar2K&tags=Weather",
            time: "2026-10-04T19:22:00Z")
        let card = app.buttons["METEOSAT-11 (MSG-4)"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue((card.value as? String)?.contains("Azimuth 178° S, elevation 33°") == true, "\(String(describing: card.value))")
    }

    // A station's panel closes on the way into its sky view: as a card it covered
    // the corner's buttons and the compass tape.
    @MainActor
    func testClosesAStationsPanelForItsSky() {
        let app = launch(link: "/?gs=48.1372,11.5756,Munich")
        openFromMenu(app, "Locations")
        // A link's station has no panel of its own until saved.
        let save = app.buttons["Save"].firstMatch
        XCTAssert(save.waitForExistence(timeout: 5))
        save.tap()
        let show = app.buttons["Show passes"].firstMatch
        XCTAssert(show.waitForExistence(timeout: 5))
        show.tap()
        // In the bar, or on a phone in its More menu.
        let more = app.navigationBars.buttons["More"]
        XCTAssert(app.navigationBars["Munich"].waitForExistence(timeout: 10))
        // Its name in the bar: a phone's buttons had left it no room.
        XCTAssert(app.navigationBars["Munich"].staticTexts["Munich"].exists)
        if more.exists {
            more.tap()
        }
        let sky = app.buttons["View the sky from here"]
        XCTAssert(sky.waitForExistence(timeout: 10))
        sky.tap()
        XCTAssert(app.buttons["Leave the sky view"].waitForExistence(timeout: 20))
        XCTAssert(sky.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Munich"].exists)
    }
}
