import Foundation
import Testing
import simd

@testable import SatvisCore

/// What the web app's custom satellites dialog makes of each paste
/// (scripts/parity/generate.mjs).
private struct CustomParity: Decodable {
    struct Satellite: Decodable {
        let name: String
        let satnum: String
        let orbitClass: OrbitClass
        let epoch: String
        let instant: String
        let temePositionKm: [Double]
    }

    struct Case: Decodable {
        let text: String
        let taken: [String]
        let satellites: [Satellite]
        let problems: [String]
    }

    let showCap: Int
    let cases: [Case]

    static func load() throws -> CustomParity {
        try Parity.section("customSatellites", as: CustomParity.self)
    }
}

@Suite struct CustomSatelliteTests {
    private static let line1 = "1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992"
    private static let line2 = "2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658"

    // Every format, and every reason a satellite is dropped, worded as the web app words it.
    @Test func parsesEveryPasteAsTheWebAppDoes() throws {
        let parity = try CustomParity.load()
        #expect(parity.showCap == CustomSatellites.showCap)
        for (index, expected) in parity.cases.enumerated() {
            let parse = CustomSatellites.parse(expected.text) { expected.taken.contains($0) }
            #expect(parse.problems == expected.problems, "case \(index)")
            #expect(parse.satellites.map(\.record.name) == expected.satellites.map(\.name), "case \(index)")
            for (satellite, want) in zip(parse.satellites, expected.satellites) {
                #expect(satellite.record.satnum == want.satnum, "case \(index), \(want.name)")
                #expect(satellite.record.orbitClass == want.orbitClass, "case \(index), \(want.name)")
                #expect(satellite.epochText == want.epoch, "case \(index), \(want.name)")
                #expect(satellite.record.isCustom)
                // To a centimetre, as the catalog's element sets are held.
                let instant = try #require(utcMilliseconds(iso: want.instant))
                let state = try SGP4Propagator(satellite.record.meanElements).state(epochMilliseconds: instant)
                let position = SIMD3(want.temePositionKm[0], want.temePositionKm[1], want.temePositionKm[2])
                #expect(distance(state.position, position) * 1000 < 0.01, "case \(index), \(want.name)")
            }
        }
    }

    // Kept as a GP payload and read back, a satellite is the one that was added.
    @Test func readsBackWhatItKept() throws {
        let parity = try CustomParity.load()
        let satellites = parity.cases.flatMap { CustomSatellites.parse($0.text).satellites }
        #expect(satellites.count > 20)
        let read = CustomSatellites.decode(CustomSatellites.encode(satellites))
        #expect(read == satellites)
        #expect(CustomSatellites.decode(Data("not json".utf8)).isEmpty)
    }

    @Test func keepsNamesThatFitALink() {
        #expect(CustomSatellites.nameFitsLink("MY ISS 🚀"))
        #expect(!CustomSatellites.nameFitsLink("MY ISS, COPY"))
        #expect(!CustomSatellites.nameFitsLink("MY~ISS"))
        // A comma under a combining mark is still a comma to a link.
        #expect(!CustomSatellites.nameFitsLink("MY ISS,\u{301}"))
        #expect(!CustomSatellites.nameFitsLink("MY ISS \u{FFFD}"))
    }

    // Its NORAD id and its name may be a catalog satellite's: its entry is its own,
    // under the Custom tag.
    @Test func standsBesideACatalogSatelliteOfItsNumberAndName() throws {
        let iss = try #require(Parity.records().first { $0.name == "ISS (ZARYA)" })
        let custom = CustomSatellites.parse("ISS (ZARYA)\n\(Self.line1)\n\(Self.line2)").satellites
        var catalog = Catalog()
        catalog.add([iss], tags: ["Stations"], group: "stations")
        let added = catalog.setCustom(custom)
        #expect(added)
        #expect(catalog.entries.count == 2)
        let id = Catalog.id(of: custom[0].record)
        #expect(id == "custom|25544|ISS (ZARYA)")
        #expect(id != Catalog.id(of: iss))
        #expect(catalog.entries[id]?.tags == [CustomSatellites.tag])
        #expect(catalog.entries(tagged: CustomSatellites.tag).map(\.id) == [id])
        // The search lists a name once, the custom satellite rather than the group's.
        #expect(catalog.search("25544").entries.map(\.id) == [id])

        // A group loaded again leaves it alone.
        catalog.add([iss], tags: ["Stations"], group: "stations")
        catalog.add([], tags: ["Stations"], group: "stations")
        #expect(catalog.entries.keys.sorted() == [id])
    }

    // Set again, the custom satellites replace those before: one gone leaves, one
    // of a name kept takes its new elements under its id.
    @Test func replacesTheCustomSatellites() throws {
        let first = CustomSatellites.parse("A\n\(Self.line1)\n\(Self.line2)\nB\n\(Self.line1)\n\(Self.line2)").satellites
        let moved = CustomSatellites.parse("B\n\(Self.line1)\n\(Self.line2.replacingOccurrences(of: "329.3296", with: "100.0000"))").satellites
        var catalog = Catalog()
        catalog.setCustom(first)
        let again = catalog.setCustom(first)
        #expect(!again)
        let replaced = catalog.setCustom(moved)
        #expect(replaced)
        #expect(catalog.entries.values.map(\.name) == ["B"])
        #expect(catalog.entriesByName { _ in true }.map(\.record) == [moved[0].record])
        let emptied = catalog.setCustom([])
        #expect(emptied)
        #expect(catalog.entries.isEmpty)
    }

    // A custom satellite removed is gone: no other satellite of its number follows on
    // from it, and it follows on from none.
    @Test func neitherHasNorIsASuccessor() throws {
        let iss = try #require(Parity.records().first { $0.name == "ISS (ZARYA)" })
        let custom = CustomSatellites.parse("MY ISS\n\(Self.line1)\n\(Self.line2)").satellites
        var catalog = Catalog()
        catalog.add([iss], tags: ["Stations"], group: "stations")
        catalog.setCustom(custom)
        #expect(catalog.entry(orSuccessorOf: "custom|25544|OLD NAME") == nil)
        #expect(catalog.entry(orSuccessorOf: "25544|OLD NAME")?.id == Catalog.id(of: iss))
        catalog.add([], tags: ["Stations"], group: "stations")
        #expect(catalog.entry(orSuccessorOf: Catalog.id(of: iss)) == nil)
    }

    // Each is drawn with its own window, beside the catalog satellite of its number.
    @Test func isSampledApartFromACatalogSatelliteOfItsNumber() async throws {
        let iss = try #require(Parity.records().first { $0.name == "ISS (ZARYA)" })
        // The same element set, but half an orbit on.
        var omm = try #require((JSONSerialization.jsonObject(with: Parity.fixture("parity-input")) as? [[String: Any]])?.first { $0["OBJECT_NAME"] as? String == "ISS (ZARYA)" })
        omm["MEAN_ANOMALY"] = ((omm["MEAN_ANOMALY"] as? Double ?? 0) + 180).truncatingRemainder(dividingBy: 360)
        let text = String(decoding: try JSONSerialization.data(withJSONObject: omm), as: UTF8.self)
        let custom = try #require(CustomSatellites.parse(text).satellites.first)
        #expect(custom.record.name == iss.name && custom.record.satnum == iss.satnum)
        let store = TrajectoryStore()
        await store.replace(with: [iss, custom.record])
        let instant = epochMilliseconds(julianDate: iss.meanElements.epoch.julianDate)
        let drawn = try #require(await store.refresh(at: instant))
        #expect(drawn.map { Catalog.id(of: $0.record) } == [Catalog.id(of: iss), Catalog.id(of: custom.record)])
        #expect(drawn[0].trajectory.positions != drawn[1].trajectory.positions)
    }
}
