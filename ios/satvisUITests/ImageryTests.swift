import XCTest

nonisolated final class ImageryTests: SatvisTestCase {
    // The Instruments tab is a table, a line an instrument CEOS lists: its name, Retired
    // once its mission is over, its finest resolution or a dash, and its bands, which a
    // press unfolds into its kind and facts; under the table, the credit CC BY asks for.
    @MainActor
    func testListsTheInstruments() {
        let app = search("INSAT-3D")
        app.buttons["Details of INSAT-3D"].tap()
        XCTAssert(app.navigationBars["INSAT-3D"].waitForExistence(timeout: 10))
        app.buttons["Instruments"].tap()
        // The full names beside the short ones where the panel has room for them, as on the web.
        let roomy = isRoomy(app)
        let imager = app.buttons["Imager (INSAT 3D), \(roomy ? "Very High Resolution Radiometer, " : "")Retired, 1 km, Bands: VIS, SWIR, MWIR, TIR"]
        XCTAssert(imager.waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Sounder (INSAT), \(roomy ? "IR Sounder, " : "")Retired, Bands: VIS, MWIR, TIR"].exists)
        let kind = app.descendants(matching: .any)["Kind, Multi-purpose imaging Vis/IR radiometer"]
        XCTAssertFalse(kind.exists)
        // No layer shows any of INSAT-3D's instruments, and each has figures for the table.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Imagery'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Also carries"].exists)
        imager.tap()
        for label in ["Very High Resolution Radiometer", "Kind, Multi-purpose imaging Vis/IR radiometer", "Resolution, 1 km", "CEOS MIM Database, CC BY 4.0"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
            // Under a phone's half-height sheet, in a lazy list.
            for _ in 0..<4 where !row.waitForExistence(timeout: 2) {
                app.collectionViews.firstMatch.swipeUp()
            }
            XCTAssert(row.exists, label)
        }
    }

    // An instrument CEOS gives no bands, resolution or imagery for is a chip under the
    // table, which unfolds its facts as a line does.
    @MainActor
    func testFoldsTheInstrumentsWithoutFiguresIntoChips() {
        let app = search("GOES 19")
        app.buttons["Details of GOES 19"].tap()
        XCTAssert(app.navigationBars["GOES 19"].waitForExistence(timeout: 10))
        app.buttons["Instruments"].tap()
        let exis = app.buttons["EXIS"]
        // Under a phone's half-height sheet, in a lazy list.
        for _ in 0..<4 where !exis.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssert(app.staticTexts["Also carries"].exists)
        for chip in ["Magnetometer (GOES)", "SEISS", "DCS (GOES)"] {
            XCTAssert(app.buttons[chip].exists, chip)
        }
        // CCOR-1 has a band, so a line.
        XCTAssertFalse(app.buttons["CCOR-1"].exists)
        XCTAssert(app.buttons["CCOR-1, \(isRoomy(app) ? "Compact Coronagraph - 1, " : "")Bands: VIS"].exists)
        exis.tap()
        let kind = app.descendants(matching: .any)["Kind, Solar irradiance monitor"]
        for _ in 0..<3 where !kind.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssert(kind.exists)
    }

    // An instrument with imagery has a button on its line that opens the Imagery tab,
    // a card a layer (ADR 0024): its picture, its type over what it pictures, and behind
    // its info button how often it updates and a link to its provider's viewer. A card's
    // Show switch draws its layer on the globe, and a press elsewhere on the card does
    // what the switch does; the Map panel opens on the group it is in, to take it off there.
    @MainActor
    func testShowsAnInstrumentsImageryFromItsLine() {
        let app = search("METEOSAT-12 (MTG-I1)")
        app.buttons["Details of METEOSAT-12 (MTG-I1)"].tap()
        XCTAssert(app.navigationBars["METEOSAT-12 (MTG-I1)"].waitForExistence(timeout: 10))
        app.buttons["Instruments"].tap()
        let button = app.buttons["Imagery of FCI"]
        XCTAssert(button.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Imagery of LI"].exists)
        button.tap()
        XCTAssert(app.buttons["Imagery (3)"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Imagery (3)"].isSelected)
        let show = app.switches["Show GeoColour as a map layer"]
        XCTAssert(show.waitForExistence(timeout: 5))
        XCTAssertEqual(show.value as? String, "0")
        flip(app, "Show GeoColour as a map layer")
        XCTAssert(waitForValue(show, "1"))
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Live view, GeoColour'")).firstMatch
        card.tap()
        XCTAssert(waitForValue(show, "0"))
        card.tap()
        XCTAssert(waitForValue(show, "1"))
        for layer in ["GeoColour", "True colour"] {
            let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Live view, \(layer) · FCI")).firstMatch
            // Under a phone's half-height sheet, in a lazy list.
            for _ in 0..<3 where !picture.waitForExistence(timeout: 2) {
                app.collectionViews.firstMatch.swipeUp()
            }
            XCTAssert(picture.exists, layer)
        }
        let about = app.buttons["About this layer"].firstMatch
        // Clear of the tab row, which the list scrolls under and which takes the tap, and of
        // the screen's foot, by short drags: a swipe at the list's top drags the sheet.
        let tabs = app.buttons["Imagery (3)"]
        let list = app.collectionViews.firstMatch
        for _ in 0..<6 where !about.isHittable || about.frame.minY < tabs.frame.maxY {
            let under = about.frame.minY < tabs.frame.maxY
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: under ? 0.8 : 0.2)))
        }
        about.tap()
        XCTAssert(app.staticTexts["Every 10 min"].firstMatch.waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Back to 2024"].firstMatch.exists)
        XCTAssert(app.links["Open in EUMETView"].firstMatch.exists)
        app.navigationBars.buttons["Close"].firstMatch.tap()
        openFromMenu(app, "Map")
        let listed = app.buttons["Live view of METEOSAT-12 (MTG-I1)"]
        XCTAssert(listed.waitForExistence(timeout: 10))
        XCTAssertEqual(listed.value as? String, "On")
        XCTAssertEqual(app.buttons["GEO satellites"].value as? String, "1 on")
        listed.tap()
        XCTAssert(waitForValue(listed, "Off"))
    }

    // The Map panel lists every layer the records carry, in groups by the satellite's
    // orbit, one open at a time (ADR 0021), a button a layer named by its type (ADR
    // 0024), and draws one from there.
    @MainActor
    func testDrawsALayerFromTheMapPanel() {
        let app = launch()
        openFromMenu(app, "Map")
        let leo = app.buttons["LEO satellites"]
        XCTAssert(leo.waitForExistence(timeout: 10))
        let terra = app.buttons["Daily mosaic of TERRA"]
        // Closed until one is opened, with no layer on.
        XCTAssertFalse(terra.exists)
        leo.tap()
        XCTAssert(terra.waitForExistence(timeout: 5))
        terra.tap()
        XCTAssert(waitForValue(terra, "On"))
        XCTAssertEqual(leo.value as? String, "1 on")
        app.buttons["GEO satellites"].tap()
        XCTAssert(app.buttons["Live view of GOES 19"].waitForExistence(timeout: 5))
        XCTAssertFalse(terra.exists)
    }

    // A composite is one row, first in its group, named by its type (ADR 0024); its
    // name's menu lists its satellites, and one opens that satellite's Imagery tab
    // (ADR 0021). A satellite's own row opens its Imagery tab at once.
    @MainActor
    func testShowsTheImageryOfACompositesSatellite() {
        let app = launch()
        openFromMenu(app, "Map")
        let geo = app.buttons["GEO satellites"]
        XCTAssert(geo.waitForExistence(timeout: 10))
        geo.tap()
        let ring = app.buttons["World mosaic, Day/Night"]
        XCTAssert(ring.waitForExistence(timeout: 5))
        XCTAssertEqual(ring.value as? String, "Off")
        XCTAssertLessThan(ring.frame.minY, app.buttons["Live view of GOES 19"].frame.minY)
        app.buttons["Show the imagery of a satellite of the world mosaic"].tap()
        XCTAssert(app.buttons["GOES 19"].waitForExistence(timeout: 5))
        let meteosat = app.buttons["METEOSAT-12 (MTG-I1)"]
        XCTAssert(meteosat.exists)
        meteosat.tap()
        XCTAssert(app.navigationBars["METEOSAT-12 (MTG-I1)"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Imagery (3)"].waitForExistence(timeout: 5))
        XCTAssert(app.buttons["Imagery (3)"].isSelected)
        // The third card, under a phone's half-height sheet, in a lazy list.
        let mosaic = app.images.matching(NSPredicate(format: "label BEGINSWITH 'World mosaic, Day/Night'")).firstMatch
        for _ in 0..<3 where !mosaic.waitForExistence(timeout: 2) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssert(mosaic.exists)

        app.navigationBars.buttons["Close"].firstMatch.tap()
        openFromMenu(app, "Map")
        // Open again on no group, as no layer is on.
        XCTAssert(geo.waitForExistence(timeout: 10))
        geo.tap()
        let goes = app.buttons["Show the imagery of GOES 19"]
        XCTAssert(goes.waitForExistence(timeout: 5))
        goes.tap()
        XCTAssert(app.navigationBars["GOES 19"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Imagery (2)"].isSelected)
    }

    // A link's `imagery` draws its layers once a loaded record carries them (ADR 0020).
    @MainActor
    func testDrawsTheImageryALinkNames() {
        let app = launch(link: "/?imagery=eumetview:mtg_fd:rgb_geocolour")
        openFromMenu(app, "Map")
        let listed = app.buttons["Live view of METEOSAT-12 (MTG-I1)"]
        XCTAssert(listed.waitForExistence(timeout: 10))
        XCTAssertEqual(listed.value as? String, "On")
    }

    // A layer that stopped is not in the groups; one a link draws is switched off above
    // them, by its label as the web names it.
    @MainActor
    func testNamesAStoppedLayerALinkDraws() {
        let app = launch(link: "/?imagery=gibs:MISR_AM1_Ellipsoid_Radiance_RGB_AN")
        openFromMenu(app, "Map")
        let listed = app.switches["True colour, nadir camera"]
        XCTAssert(listed.waitForExistence(timeout: 10))
        XCTAssertEqual(listed.value as? String, "1")
    }

    // An instrument's imagery button opens the Imagery tab at that instrument's first
    // card, here the second, as a stopped layer's card comes last; the tab opened from
    // the tab row starts at the top.
    @MainActor
    func testOpensTheImageryTabAtTheInstrumentsCard() {
        let app = search("TERRA")
        app.buttons["Details of TERRA"].tap()
        XCTAssert(app.navigationBars["TERRA"].waitForExistence(timeout: 10))
        app.buttons["Instruments"].tap()
        let button = app.buttons["Imagery of MISR"]
        XCTAssert(button.waitForExistence(timeout: 5))
        button.tap()
        let tabs = app.buttons["Imagery (2)"]
        XCTAssert(tabs.waitForExistence(timeout: 5))
        let misr = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Daily mosaic, True colour (nadir camera) · MISR'")).firstMatch
        XCTAssert(misr.waitForExistence(timeout: 5))
        // Whole, and under the pinned tab row, once the scroll has settled.
        let list = app.collectionViews.firstMatch
        let shown = NSPredicate { _, _ in misr.frame.minY >= tabs.frame.maxY && misr.frame.maxY <= list.frame.maxY }
        wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 5)
        // Another tab, then back: the focus is forgotten, and the first card on top.
        app.buttons["Instruments"].tap()
        XCTAssert(button.waitForExistence(timeout: 5))
        tabs.tap()
        let modis = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Daily mosaic, True colour · MODIS'")).firstMatch
        XCTAssert(modis.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(modis.frame.minY, tabs.frame.maxY)
        XCTAssertLessThan(modis.frame.minY, tabs.frame.maxY + 60)
    }
}
