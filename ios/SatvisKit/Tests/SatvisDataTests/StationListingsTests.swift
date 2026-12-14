import Foundation
import SatvisCore
import SatvisData
import Testing

@MainActor
@Suite struct StationListingsTests {
    private let layer = SatelliteDetails.GranuleLayer(token: "gibs:L", provider: .gibs, layer: "L", granules: ["C1-X"], pictures: nil)
    private let point = GroundPoint(latitude: 48, longitude: 11)

    @Test func sharesConcurrentRequestsAndRetriesFailures() async {
        var calls = 0
        let listings = StationListings { _, _ in
            calls += 1
            return calls == 1 ? nil : []
        }
        let first = Task.immediate { await listings.overpasses(layer, point: point) }
        let second = Task.immediate { await listings.overpasses(layer, point: point) }
        #expect(await first.value == nil)
        #expect(await second.value == nil)
        #expect(calls == 1)
        #expect(await listings.overpasses(layer, point: point) == [])
        #expect(calls == 2)
    }

    @Test func sharesOnlyFreshAnswersForTheSameQuery() async {
        var calls = 0
        let listings = StationListings { _, _ in
            calls += 1
            return []
        }
        let now = Date()
        #expect(listings.cached(layer, point: point, now: now) == nil)
        _ = await listings.overpasses(layer, point: point, now: now)
        #expect(listings.cached(layer, point: point, now: now) == [])
        _ = await listings.overpasses(layer, point: point, now: now.addingTimeInterval(599))
        #expect(calls == 1)
        _ = await listings.overpasses(layer, point: GroundPoint(latitude: 48, longitude: 12), now: now.addingTimeInterval(599))
        #expect(calls == 2)
        #expect(listings.cached(layer, point: point, now: now.addingTimeInterval(600)) == nil)
        _ = await listings.overpasses(layer, point: point, now: now.addingTimeInterval(600))
        #expect(calls == 3)
    }
}
