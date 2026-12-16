import Foundation
import Testing

@testable import SatvisCore

/// Which changes to the view are steps Undo takes back, and to what (`ViewHistory`),
/// as the web app's url sync pushes or replaces its history entries.
@Suite struct ViewHistoryTests {
    private let start = 1_790_000_000_000.0
    private let minute = 60_000.0

    private func view(_ query: String, preset: String? = nil) -> Link {
        Link(preset: preset, query: LinkQuery(parsing: query))
    }

    @Test func stepsBackFromEachChangeToTheViewBeforeIt() {
        var history = ViewHistory()
        let clock = SimulationClock(real: start)
        let first = history.record(view(""), clock: clock, at: start)
        let base = history.record(view("layers=BlackMarble"), clock: clock, at: start + minute)
        // Seen again, it is no change.
        let again = history.record(view("layers=BlackMarble"), clock: clock, at: start + 2 * minute)
        let terrain = history.record(view("layers=BlackMarble&terrain=ReEarth"), clock: clock, at: start + 3 * minute)
        #expect(first == nil)
        #expect(base == ViewHistory.Step(link: view(""), name: "Base Map"))
        #expect(again == nil)
        #expect(terrain == ViewHistory.Step(link: view("layers=BlackMarble"), name: "Terrain"))
    }

    // The clock alone replaces the step it is on, so the view left keeps the time
    // its clock showed as it was left, not as the change before it was made.
    @Test func keepsTheTimeTheViewWasLeftAt() {
        var history = ViewHistory()
        var clock = SimulationClock(real: start)
        _ = history.record(view(""), clock: clock, at: start)
        // Ten hours back at 14:14, playing.
        clock.scrub(to: start - 600 * minute, at: start + minute)
        let scrubbed = history.record(view(""), clock: clock, at: start + minute)
        let fps = history.record(view("fps=true"), clock: clock, at: start + 11 * minute)
        // A change that moves the clock with the view leaves the clock as it was.
        var replay = clock
        replay.scrub(to: start, at: start + 12 * minute)
        let track = history.record(view("fps=true&track=ISS+(ZARYA)"), clock: replay, at: start + 12 * minute)
        #expect(scrubbed == nil)
        #expect(fps == ViewHistory.Step(link: view("time=2026-09-21T04:23Z"), name: "FPS"))
        #expect(track == ViewHistory.Step(link: view("fps=true&time=2026-09-21T04:24Z"), name: "Track"))
    }

    @Test func replacesTheStepForTheReplaysLayerAlone() {
        var history = ViewHistory()
        let clock = SimulationClock(real: start)
        _ = history.record(view("replay=Munich"), clock: clock, at: start)
        let layer = history.record(view("replay=Munich&replaylayer=cmr:B"), clock: clock, at: start)
        let ended = history.record(view("replaylayer=cmr:B"), clock: clock, at: start)
        #expect(layer == nil)
        #expect(ended == ViewHistory.Step(link: view("replay=Munich&replaylayer=cmr:B"), name: "Overpass Replay"))
    }

    // However long a link takes to show, it is one step, back to the view and the
    // time it left.
    @Test func makesALinkOpenedOneStep() {
        var history = ViewHistory()
        var clock = SimulationClock(pinnedAt: start - 600 * minute, real: start)
        _ = history.record(view("tags=GNSS"), clock: clock, at: start)
        history.beginOpening(at: start + 2 * minute)
        clock.goLive(at: start + 5 * minute)
        let opened = history.endOpening(view("tags=Weather&scene=Sky&gs=46.5935,7.9091", preset: "ot"), clock: clock, makesStep: true)
        #expect(opened == ViewHistory.Step(link: view("tags=GNSS&time=2026-09-21T04:15Z"), name: "Sky View"))

        // A step taken back makes none, but the view it shows is the one to step back to.
        history.beginOpening(at: start + 6 * minute)
        let restored = history.endOpening(view("tags=GNSS"), clock: clock, makesStep: false)
        let satellite = history.record(view("tags=GNSS&sats=ISS+(ZARYA)"), clock: clock, at: start + 7 * minute)
        #expect(restored == nil)
        #expect(satellite == ViewHistory.Step(link: view("tags=GNSS"), name: "Satellites"))

        // One that changes nothing is no step.
        history.beginOpening(at: start + 8 * minute)
        let same = history.endOpening(view("tags=GNSS&sats=ISS+(ZARYA)"), clock: clock, makesStep: true)
        #expect(same == nil)
    }

    // Saved, a link's station leaves the link but stays on the globe.
    @Test func makesNoStepOfAStationSaved() {
        var history = ViewHistory()
        let clock = SimulationClock(real: start)
        let munich = LinkStation(latitude: 48.1372, longitude: 11.5756, name: "Munich")
        _ = history.record(view("gs=48.1372,11.5756,Munich_46.5935,7.9091"), clock: clock, at: start)
        let saved = history.record(view("gs=46.5935,7.9091"), clock: clock, at: start, saved: [munich])
        let removed = history.record(view(""), clock: clock, at: start, saved: [munich])
        #expect(saved == nil)
        #expect(removed == ViewHistory.Step(link: view("gs=46.5935,7.9091"), name: "Locations"))
    }

    @Test func namesWhatChangedAsTheMenuSaysIt() {
        func name(_ before: String, _ after: String, preset: String? = nil) -> String? {
            var history = ViewHistory()
            let clock = SimulationClock(real: start)
            _ = history.record(view(before), clock: clock, at: start)
            return history.record(view(after, preset: preset), clock: clock, at: start)?.name
        }
        #expect(name("", "track=ISS+(ZARYA)") == "Track")
        #expect(name("track=ISS+(ZARYA)", "") == "Stop Tracking")
        #expect(name("track=ISS+(ZARYA)", "track=") == "Stop Tracking")
        #expect(name("", "gs=46.5935,7.9091&scene=Sky&terrain=ReEarth") == "Sky View")
        #expect(name("gs=46.5935,7.9091&scene=Sky", "") == "Leave the Sky View")
        #expect(name("gs=46.5935,7.9091&scene=Sky", "scene=2D") == "Leave the Sky View")
        #expect(name("", "scene=2D") == "2D Map")
        #expect(name("scene=2D", "") == "3D Globe")
        #expect(name("scene=2D", "scene=3D") == "3D Globe")
        #expect(name("scene=3D", "") == "2D Map")
        #expect(name("tags=GNSS", "tags=GNSS,Weather&xsats=GOES+19") == "Satellites")
        #expect(name("", "elements=Point") == "Components")
        #expect(name("", "framerate=max") == "Frame Rate")
        #expect(name("", "bench=true") == "Benchmark")
        #expect(name("", "terrain=ReEarth&stars=DeepStar2K") == "View Change")
        #expect(name("tags=OT", "tags=OT", preset: "ot") == "View Change")
        #expect(name("", "utm_source=x") == "View Change")
    }
}
