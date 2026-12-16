import Foundation

/// A satellite's positions on a uniform time grid anchored to its element set's
/// epoch, 120 an orbit, from half an orbit back to one and a half forward: the
/// web app's sampled trajectory (`SampledTrajectory`, `trajectoryWindow.ts`).
/// Positions are in the pseudo-fixed frame, in metres, and are read back by a
/// six-node Lagrange interpolation, as `GridPositionProperty` reads them.
public struct SampledTrajectory: Sendable {
    static let samplesPerOrbit = 120.0
    static let orbitsBack = 0.5
    static let orbitsForward = 1.5
    /// Nodes per interpolation: a quintic, which the web app chose because a cubic
    /// was kilometres out on long, eccentric orbits.
    public static let stencil = 6

    /// The instant grid index 0 falls on: the element set's epoch.
    public let anchorMilliseconds: Double
    public let stepMilliseconds: Double
    /// The grid index of `positions[0]`.
    public let firstIndex: Int
    /// NaN where SGP4 refused the instant, e.g. once a satellite has decayed.
    public let positions: SamplePositions

    /// Samples the window around `epochMilliseconds`. A node SGP4 refuses is left
    /// out on its own, as the web app's sampler skips it, so a satellite is hidden
    /// only where its interpolation needs one. Nil when SGP4 refuses every node.
    public init?(_ propagator: SGP4Propagator, around epochMilliseconds: Double) {
        self.init(propagator, around: epochMilliseconds, reusing: nil)
    }

    /// As above, taking the nodes it shares with `previous` from it: the grid is the
    /// epoch's, so they fall on the same instants, and a window resampled as it goes
    /// stale shares three quarters of them, which SGP4 took most of the refresh to
    /// work out again. Internal: only a grid is checked, so `previous` must be the
    /// same propagator's window, as `TrajectoryStore` keeps it.
    init?(_ propagator: SGP4Propagator, around epochMilliseconds: Double, reusing previous: SampledTrajectory?) {
        // As the web app's sgp4Worker grids it: one revolution of the mean motion
        // SGP4 recovered, over the sampling rate.
        let periodMilliseconds = Self.periodMilliseconds(propagator)
        guard periodMilliseconds.isFinite, periodMilliseconds > 0, epochMilliseconds.isFinite else {
            return nil
        }
        let anchor = SatvisCore.epochMilliseconds(julianDate: propagator.epochJulianDate)
        let step = periodMilliseconds / Self.samplesPerOrbit
        let first = Int(((epochMilliseconds - Self.orbitsBack * periodMilliseconds - anchor) / step).rounded(.down)) - Self.stencil / 2
        let last = Int(((epochMilliseconds + Self.orbitsForward * periodMilliseconds - anchor) / step).rounded(.up)) + Self.stencil / 2
        var positions = SamplePositions(capacity: last - first + 1)
        var propagated = false
        let kept = previous.flatMap { $0.anchorMilliseconds == anchor && $0.stepMilliseconds == step ? $0 : nil }
        for index in first...last {
            if let kept, case let offset = index - kept.firstIndex, kept.positions.indices.contains(offset) {
                let position = kept.positions[offset]
                propagated = propagated || position.x.isFinite
                positions.append(position)
                continue
            }
            let instant = anchor + Double(index) * step
            // Propagated at the whole millisecond a JavaScript Date holds, and rotated
            // from the truncated anchor, both as the web app does.
            guard let state = try? propagator.state(epochMilliseconds: instant.rounded(.towardZero)) else {
                positions.append(SIMD3(repeating: .nan))
                continue
            }
            propagated = true
            positions.append(temeToFixed(state.position * 1000, epochMilliseconds: anchor.rounded(.towardZero) + Double(index) * step))
        }
        guard propagated else {
            return nil
        }
        self.anchorMilliseconds = anchor
        self.stepMilliseconds = step
        self.firstIndex = first
        self.positions = positions
    }

    /// Where an interpolation at this instant starts in `positions`, and how far
    /// past that node it is, in steps (2 ≤ fraction < 3 for a centred stencil).
    /// Nil outside the samples, and where one of its nodes was refused.
    public func stencil(at epochMilliseconds: Double) -> (start: Int, offset: Double)? {
        guard
            let (start, offset) = Self.stencil(
                at: epochMilliseconds, anchor: anchorMilliseconds, step: stepMilliseconds, firstIndex: firstIndex, count: positions.count),
            positions[start..<start + Self.stencil].allSatisfy({ $0.x.isFinite })
        else {
            return nil
        }
        return (start, offset)
    }

    /// The stencil of a window with these bounds, its nodes' refusals aside: what
    /// a caller holding thousands of windows works out from a few numbers each,
    /// without reading the positions.
    public static func stencil(at epochMilliseconds: Double, anchor: Double, step: Double, firstIndex: Int, count: Int) -> (start: Int, offset: Double)? {
        let u = (epochMilliseconds - anchor) / step - Double(firstIndex)
        // Checked before it becomes an Int, which traps on a NaN or a huge value.
        guard u >= 0, u < Double(count) else {
            return nil
        }
        let start = Int(u.rounded(.down)) - (stencil / 2 - 1)
        guard start >= 0, start + stencil <= count else {
            return nil
        }
        return (start, u - Double(start))
    }

    /// Whether `other` holds these very samples, as a window kept through a refresh
    /// does: the same grid, and the same storage rather than equal values.
    public func hasSamples(of other: SampledTrajectory) -> Bool {
        anchorMilliseconds == other.anchorMilliseconds && stepMilliseconds == other.stepMilliseconds && firstIndex == other.firstIndex
            && positions.sharesStorage(with: other.positions)
    }

    /// Whether SGP4 gave every node: then no stencil needs its nodes checked.
    public var isComplete: Bool {
        positions.allSatisfy { $0.x.isFinite }
    }

    public func position(at epochMilliseconds: Double) -> SIMD3<Double>? {
        guard let (start, offset) = stencil(at: epochMilliseconds) else {
            return nil
        }
        let weights = lagrangeWeights(offset)
        var sum = SIMD3<Double>()
        for node in 0..<Self.stencil {
            sum += weights[node] * positions[start + node]
        }
        return sum
    }

    /// The instant of `positions[0]`, in UTC milliseconds.
    public var startMilliseconds: Double {
        anchorMilliseconds + Double(firstIndex) * stepMilliseconds
    }

    /// Whether the window still has a full half orbit behind and an orbit ahead of
    /// this instant. Refill it when not.
    public func isFresh(at epochMilliseconds: Double) -> Bool {
        let period = stepMilliseconds * Self.samplesPerOrbit
        let start = startMilliseconds
        let end = start + Double(positions.count - 1) * stepMilliseconds
        return epochMilliseconds >= start + 0.25 * period && epochMilliseconds <= end - period
    }
}

/// A window's positions, three doubles each: as `SIMD3<Double>` each took 32
/// bytes, padded as a SIMD4, and 16,600 satellites' windows some 135 MB.
public struct SamplePositions: RandomAccessCollection, Sendable, Equatable {
    private var storage: [Double] = []

    init(capacity: Int) {
        storage.reserveCapacity(3 * capacity)
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { storage.count / 3 }

    public subscript(index: Int) -> SIMD3<Double> {
        SIMD3(storage[3 * index], storage[3 * index + 1], storage[3 * index + 2])
    }

    /// Whether both are the same array, not only equal ones.
    func sharesStorage(with other: SamplePositions) -> Bool {
        storage.count == other.storage.count
            && storage.withUnsafeBufferPointer { mine in other.storage.withUnsafeBufferPointer { $0.baseAddress == mine.baseAddress } }
    }

    mutating func append(_ position: SIMD3<Double>) {
        // One at a time: `+= [x, y, z]` allocated an array a node.
        storage.append(position.x)
        storage.append(position.y)
        storage.append(position.z)
    }
}

extension SampledTrajectory {
    /// One revolution of the mean motion SGP4 recovered.
    static func periodMilliseconds(_ propagator: SGP4Propagator) -> Double {
        2 * Double.pi / propagator.meanMotion * 60_000
    }
}

/// The Lagrange basis on nodes 0...5 at `u`, in the first six lanes. The Metal
/// shader computes the same. Not an array: allocating one was most of the cost
/// of an interpolation.
func lagrangeWeights(_ u: Double) -> SIMD8<Double> {
    var weights = SIMD8<Double>()
    for j in 0..<SampledTrajectory.stencil {
        var weight = 1.0
        for m in 0..<SampledTrajectory.stencil where m != j {
            weight *= (u - Double(m)) / Double(j - m)
        }
        weights[j] = weight
    }
    return weights
}
