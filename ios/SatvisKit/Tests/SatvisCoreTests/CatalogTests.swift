import Foundation
import Testing

@testable import SatvisCore

@Suite struct CatalogTests {
    private func catalog() throws -> Catalog {
        let records = try Parity.records()
        var catalog = Catalog()
        catalog.add(Array(records[0..<2]), tags: ["Weather"], group: "weather")
        catalog.add(Array(records[1..<4]), tags: ["Active"], group: "active")
        return catalog
    }

    @Test func keepsASatelliteOnceWithEveryGroupsTags() throws {
        let catalog = try catalog()
        #expect(catalog.entries.count == 4)
        #expect(catalog.entries.values.first { $0.name == "METOP-C" }?.tags == ["Weather", "Active"])
        #expect(catalog.entries.values.first { $0.name == "METOP-C" }?.groups == ["weather", "active"])
    }

    // The search finds a satellite by any part of its name or catalog number, as the web
    // app's matches a part of "NAME SATNUM", and lists the groups it names first.
    @Test func searchesNamesNumbersAndGroups() throws {
        let catalog = try catalog()
        #expect(catalog.search("metop").entries.map(\.name) == ["METOP-C"])
        #expect(catalog.search("25544").entries.map(\.name) == ["ISS (ZARYA)"])
        #expect(catalog.search(" 2554 ").entries.map(\.name) == ["ISS (ZARYA)"])
        #expect(catalog.search("zarya) 255").entries.map(\.name) == ["ISS (ZARYA)"])
        #expect(catalog.search("(zarya)255").isEmpty)
        #expect(catalog.search("4368").entries.map(\.name) == ["METOP-C"])
        #expect(catalog.search("19 60").entries.map(\.name) == ["GOES 19"])
        #expect(catalog.search("   ").isEmpty)

        let tags = ["Active", "GPS", "Weather"]
        #expect(catalog.search("weather", tags: tags) == CatalogMatches(tags: ["Weather"], entries: []))
        let both = catalog.search("gps", tags: tags)
        #expect(both.tags == ["GPS"])
        #expect(both.entries.map(\.satnum) == ["26407"])
    }

    // A satellite another group renamed is in the catalog under both names: the
    // search-only group's copy is left out where a browsable group serves its number,
    // and the copy kept where it is the only one.
    @Test func searchLeavesOutASearchOnlyCopyOfARenamedSatellite() throws {
        let records = try Parity.records()
        var renamed = records[0]
        renamed.name = "ISS"
        var catalog = Catalog()
        catalog.add([records[0], records[1]], tags: ["Everything"], group: "catalog")
        catalog.add([renamed], tags: ["Stations"], group: "stations")

        #expect(catalog.search("25544").entries.map(\.name) == ["ISS", "ISS (ZARYA)"])
        #expect(catalog.search("25544", searchOnly: ["Everything"]).entries.map(\.name) == ["ISS"])
        #expect(catalog.search("METOP", searchOnly: ["Everything"]).entries.map(\.name) == ["METOP-C"])
        // A copy that a browsable group also serves is no search-only copy.
        catalog.add([records[0]], tags: ["Active"], group: "active")
        #expect(catalog.search("25544", searchOnly: ["Everything"]).entries.map(\.name) == ["ISS", "ISS (ZARYA)"])
    }

    // Activation goes by name, so two catalog numbers under one name are one result.
    @Test func searchListsANameOnce() throws {
        let records = try Parity.records()
        var other = records[1]
        other.name = records[0].name
        if case .omm(let objectID, _) = other.elements {
            other.elements = .omm(objectID: objectID, noradCatID: "99999")
        }
        var catalog = Catalog()
        catalog.add([records[0], other], tags: ["Weather"], group: "weather")
        #expect(catalog.entries.count == 2)
        #expect(catalog.search("zarya").entries.map(\.satnum) == ["25544"])
        #expect(catalog.search("99999").entries.map(\.satnum) == ["99999"])
    }

    @Test func activatesByTagLessOptOutsPlusByName() throws {
        let catalog = try catalog()
        let metop = try #require(catalog.entries.values.first { $0.name == "METOP-C" })
        let goes = try #require(catalog.entries.values.first { $0.name == "GOES 19" })
        var activation = Activation(enabledTags: ["Weather"])
        #expect(activation.active(in: catalog).map(\.name) == ["ISS (ZARYA)", "METOP-C"])

        activation.setSatellite(metop, enabled: false)
        activation.setSatellite(goes, enabled: true)
        let counts = activation.tagCounts(in: catalog)
        #expect(counts["Weather"]! == (1, 2))
        #expect(counts["Active"]! == (1, 3))
        #expect(counts.count == 2)
        #expect(activation.active(in: catalog).map(\.name) == ["GOES 19", "ISS (ZARYA)"])
        #expect(activation.active(in: catalog, tracked: "METOP-C").count == 3)

        // A group switched on again takes back its opt-outs.
        activation.setTag("Weather", enabled: true, members: catalog.entries(tagged: "Weather"))
        #expect(activation.disabledSatellites.isEmpty)
        activation.setTag("Active", enabled: false, members: catalog.entries(tagged: "Active"))
        #expect(!activation.enabledSatellites.contains("GOES 19"))
    }

    @Test func enablesAndForgetsByName() {
        var activation = Activation(enabledTags: ["Weather"], enabledSatellites: ["GOES 19"], disabledSatellites: ["METOP-C", "NOAA 18"])
        activation.enable(named: ["METOP-C", "NOAA 19"])
        #expect(activation.enabledSatellites == ["GOES 19", "METOP-C", "NOAA 19"])
        #expect(activation.disabledSatellites == ["NOAA 18"])
        activation.forget("NOAA 18")
        activation.forget("GOES 19")
        #expect(activation == Activation(enabledTags: ["Weather"], enabledSatellites: ["METOP-C", "NOAA 19"]))
    }
}

@Suite struct CatalogRefreshTests {
    // A group fetched again brings newer element sets; an older one never wins.
    @Test func takesTheNewerElementSet() throws {
        let records = try Parity.records()
        var catalog = Catalog()
        var changed = catalog.add([records[0]], tags: ["Weather"], group: "weather")
        #expect(changed)
        changed = catalog.add([records[0]], tags: ["Weather"], group: "weather")
        #expect(!changed)

        var newer = records[0]
        newer.meanElements.epoch.dayOfYear += 1
        newer.meanElements.meanAnomaly += 1
        changed = catalog.add([newer], tags: ["Weather"], group: "weather")
        #expect(changed)
        #expect(catalog.entries.values.first?.record == newer)
        changed = catalog.add([records[0]], tags: ["Weather"], group: "weather")
        #expect(!changed)
        #expect(catalog.entries.values.first?.record == newer)
    }

    // A satellite gone under its old name is followed by its catalog number: to the
    // newest element set where two entries share it, whatever order the dictionary lists them in.
    @Test func followsARenamedSatelliteToItsNewestElementSet() throws {
        let records = try Parity.records()
        var older = records[0]
        older.name = "OBJECT B"
        var newer = records[0]
        newer.name = "OBJECT C"
        newer.meanElements.epoch.dayOfYear += 1
        var catalog = Catalog()
        catalog.add([older, newer, records[1]], tags: ["Weather"], group: "weather")

        let gone = "\(records[0].satnum)|OBJECT A"
        #expect(catalog.entry(orSuccessorOf: gone)?.name == "OBJECT C")
        let found = catalog.entries(orSuccessorsOf: [gone, Catalog.id(of: records[1]), "99999|DECAYED"])
        #expect(found.mapValues(\.name) == [gone: "OBJECT C", Catalog.id(of: records[1]): records[1].name])
    }

    // A group's newer copy is the whole group: what it no longer serves, renamed
    // or decayed since the copy kept on disk, leaves it.
    @Test func dropsWhatAGroupNoLongerServes() throws {
        let records = try Parity.records()
        var catalog = Catalog()
        catalog.add(Array(records[0..<2]), tags: ["Weather"], group: "weather")
        catalog.add(Array(records[1..<4]), tags: ["Active"], group: "active")
        var changed = catalog.add([records[2], records[3]], tags: ["Active"], group: "active")
        #expect(changed)

        // METOP-C, still served by Weather, keeps only Weather's tag.
        let metop = try #require(catalog.entries.values.first { $0.name == records[1].name })
        #expect(metop.groups == ["weather"])
        #expect(metop.tags == ["Weather"])
        #expect(catalog.entries.count == 4)

        // Served by no group, it goes.
        changed = catalog.add([records[0]], tags: ["Weather"], group: "weather")
        #expect(changed)
        #expect(!catalog.entries.values.contains { $0.name == records[1].name })
        #expect(catalog.entries.count == 3)
    }
}
