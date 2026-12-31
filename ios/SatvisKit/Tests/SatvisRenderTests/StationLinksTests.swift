import Testing

@testable import SatvisRender

@Suite struct StationLinksTests {
    private func link(_ satellite: String, _ start: Double, _ end: Double) -> StationLink {
        StationLink(satellite: satellite, latitude: 48, longitude: 11, start: start, end: end)
    }

    /// Whichever way the clock goes, the links drawn are those under way, both ends included,
    /// and hold for as long as the span says.
    @Test func drawsThePassesUnderWay() {
        let all = [link("a", 100, 200), link("b", 150, 300), link("c", 400, 500)]
        var links = StationLinks(all)
        for time in [0, 100, 149, 150, 200, 200.5, 300, 350, 450, 501, 175, 99, 1000] {
            links.advance(to: time)
            #expect(links.active == all.filter { $0.start <= time && time <= $0.end }, "at \(time)")
            #expect(links.span.contains(time))
        }
        links.advance(to: 160)
        #expect(links.span == 150..<200.0.nextUp)
        links.advance(to: 1000)
        #expect(links.span == 500.0.nextUp..<Double.infinity)
    }

    @Test func holdsForGoodWithNone() {
        var links = StationLinks()
        links.advance(to: 5)
        #expect(links.active.isEmpty)
        #expect(links.span == -Double.infinity..<Double.infinity)
    }
}
