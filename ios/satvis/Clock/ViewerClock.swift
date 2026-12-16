import Foundation
import Observation
import SatvisCore

/// The clock everything is drawn at, for the views to read and steer.
@Observable
final class ViewerClock {
    private(set) var clock: SimulationClock

    /// `SATVIS_TIME` in the launch environment (ISO 8601, UTC) pins the clock at
    /// that instant, paused, for screenshots and tests.
    static let launchTime: Double? = ProcessInfo.processInfo.environment["SATVIS_TIME"]
        .flatMap { try? Date($0, strategy: .iso8601) }
        .map { ($0.timeIntervalSince1970 * 1000).rounded(.down) }

    init() {
        let real = Self.real()
        if let launchTime = Self.launchTime {
            var clock = SimulationClock(pinnedAt: launchTime, real: real)
            clock.setPlaying(false, at: real)
            self.clock = clock
        } else {
            clock = SimulationClock(real: real)
        }
    }

    static func real() -> Double {
        (Date().timeIntervalSince1970 * 1000).rounded(.down)
    }

    /// The instant to draw, now.
    func now() -> Double {
        clock.time(at: Self.real())
    }

    /// The instant to draw a frame shown `ahead` seconds from now, unrounded, as
    /// frames are not a whole number of milliseconds apart.
    func instant(ahead: Double) -> Double {
        clock.time(at: (Date().timeIntervalSince1970 + ahead) * 1000)
    }

    func togglePlaying() {
        clock.setPlaying(!clock.isPlaying, at: Self.real())
    }

    /// Leaves the clock untouched when it already is.
    func setPlaying(_ playing: Bool) {
        if clock.isPlaying != playing {
            togglePlaying()
        }
    }

    func setMultiplier(_ multiplier: Double) {
        clock.setMultiplier(multiplier, at: Self.real())
    }

    /// `rungs` up the speed ladder, down where negative; nothing past its ends.
    func step(rungs: Int) {
        if let multiplier = clock.multiplier(steppedBy: rungs) {
            setMultiplier(multiplier)
        }
    }

    func scrub(to time: Double) {
        clock.scrub(to: time, at: Self.real())
    }

    func goLive() {
        clock.goLive(at: Self.real())
    }
}
