import Metal
import SatvisCore
import simd

/// One satellite to draw: where it is over its window, what it is called, its
/// colour, and what its sensor covers.
public struct PointSatellite: Sendable {
    /// The catalog entry's identity, which picking and tracking answer with.
    public var id: String
    public var name: String
    public var trajectory: SampledTrajectory
    /// sRGB.
    public var color: SIMD4<Float>
    /// Nil where the web app draws none: for every satellite not in a low orbit.
    public var footprint: Footprint?
    /// Its 3D model, as a model manifest gives it (ADR 0007); nil for the
    /// satellites none lists.
    public var model: SatelliteModel?

    public init(
        id: String, name: String, trajectory: SampledTrajectory, color: SIMD4<Float>, footprint: Footprint? = nil, model: SatelliteModel? = nil
    ) {
        self.id = id
        self.name = name
        self.trajectory = trajectory
        self.color = color
        self.footprint = footprint
        self.model = model
    }
}

/// What a satellite's sensor sees, for its ground track and its sensor cone.
public struct Footprint: Sendable, Hashable {
    /// How far the ground track reaches either side of the flight direction.
    public var swath: SwathExtents
    /// The sensor cone's half angle, in degrees.
    public var coneHalfAngleDegrees: Double

    public init(swath: SwathExtents, coneHalfAngleDegrees: Double) {
        self.swath = swath
        self.coneHalfAngleDegrees = coneHalfAngleDegrees
    }
}

extension OrbitClass {
    /// The web app's ORBIT_CLASS_COLOR (src/config/orbitClass.ts), in sRGB.
    public var color: SIMD4<Float> {
        switch self {
        case .leo: SIMD4(0xb8, 0xc4, 0xc4, 0xff) / 255
        case .meo: SIMD4(0x56, 0xb4, 0xe9, 0xff) / 255
        case .geo: SIMD4(0xe6, 0x9f, 0x00, 0xff) / 255
        case .heo: SIMD4(0xcc, 0x79, 0xa7, 0xff) / 255
        }
    }
}

/// Mirrors `PointInstance` in Shaders/Points.msl.
struct PointInstance {
    var color: SIMD4<Float>
    var sampleStart: UInt32
    var sampleCount: UInt32
    var stepSeconds: Float
    /// 1 where its orbit is near enough a circle for its line to step over samples
    /// (`lineStride` in Shaders/Lines.msl, `PreparedSatellites.circularRadiusRatio`).
    var mayStep: UInt32
}

/// What finding a satellite's stencil needs of its trajectory, packed with every
/// other satellite's into one array: a frame reads it in order, where reading
/// each trajectory took 41% of the CPU with 16,000 satellites on an iPad mini,
/// most of it waiting on memory.
struct StencilWindow {
    var anchor: Double
    var step: Double
    var firstIndex: Int
    var count: Int
    /// Every node propagated, so no stencil's nodes need checking.
    var isComplete: Bool

    init(_ trajectory: SampledTrajectory) {
        anchor = trajectory.anchorMilliseconds
        step = trajectory.stepMilliseconds
        firstIndex = trajectory.firstIndex
        count = trajectory.positions.count
        isComplete = trajectory.isComplete
    }
}

/// Mirrors `PointFrame` in Shaders/Points.msl.
struct PointFrame {
    var stencilStart: UInt32
    var offset: Float
    var modelPoints: Float = 0
}

/// The satellites ready to draw: their samples and instances in GPU buffers, and
/// their labels. Packed off the main thread (`GlobeRenderer.prepare`), because the
/// samples of ten thousand satellites run to tens of megabytes.
struct PreparedSatellites: @unchecked Sendable {
    /// The most an orbit's radius may vary for its line to step over samples: an
    /// eccentricity of about 0.03. Samples are a fixed time apart, so at perigee
    /// each covers 1.06 times a circle's arc there and its chord sags 1.12 times
    /// as far; near a Molniya orbit's perigee, nine times the arc.
    static let circularRadiusRatio = 1.06

    /// Whether an orbit between `lowest` and `highest` metres from the Earth's
    /// centre is near enough a circle for its line to step over samples.
    static func mayStep(lowest: Double, highest: Double) -> Bool {
        highest <= circularRadiusRatio * lowest
    }

    let satellites: [PointSatellite]
    let samples: MTLBuffer?
    let instances: MTLBuffer?
    private(set) var labels: LabelText?
    /// The scale `labels` was set at.
    private(set) var labelScale: Double?
    /// The sensor cones, for the satellites that have one.
    let cones: (buffer: MTLBuffer, count: Int)?
    /// The satellites with a 3D model, by index: a handful among thousands.
    let modelled: [Int]
    /// Each satellite's, in the same order.
    let windows: [StencilWindow]
    /// How fast what each satellite draws can move, in the same order; nil for one
    /// with no sample.
    let motions: [OrbitMotion?]
    /// Each satellite's place by its id, the first where two share one. Built
    /// with the buffers, off the main thread: 6 ms of it on an iPad mini for
    /// 16,762 satellites.
    let indexByID: [String: Int]

    /// Without a `labelScale`, no labels (`labelled`). What `previous` packed of a
    /// satellite whose samples it shares, and its labels where every name is the
    /// same, are taken from it rather than worked out again: a refresh resamples
    /// a few windows and hands over the whole set, and packing all 16,849 cached
    /// satellites took 21 ms of a core on an M4 Pro, every refresh.
    init(_ satellites: [PointSatellite], device: MTLDevice, labelScale: Double?, reusing previous: PreparedSatellites? = nil) {
        self.satellites = satellites
        // A refresh hands over the same satellites in the same order: then their
        // places are the previous set's, without hashing every id again.
        let samePlaces =
            previous.map { previous in
                previous.satellites.count == satellites.count && zip(previous.satellites, satellites).allSatisfy { $0.id == $1.id }
            } ?? false
        indexByID =
            samePlaces
            ? previous!.indexByID : Dictionary(satellites.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        modelled = satellites.indices.filter { satellites[$0].model != nil }
        let sampleCount = satellites.reduce(0) { $0 + $1.trajectory.positions.count }
        guard sampleCount > 0,
            let samples = device.makeBuffer(length: sampleCount * 3 * MemoryLayout<Float>.stride, options: .storageModeShared),
            let instances = device.makeBuffer(length: satellites.count * MemoryLayout<PointInstance>.stride, options: .storageModeShared)
        else {
            self.samples = nil
            self.instances = nil
            labels = nil
            cones = nil
            motions = []
            windows = satellites.map { StencilWindow($0.trajectory) }
            return
        }
        // Written in place: no intermediate array of the whole set.
        let floats = samples.contents().bindMemory(to: Float.self, capacity: sampleCount * 3)
        let instanceList = instances.contents().bindMemory(to: PointInstance.self, capacity: satellites.count)
        let old = previous.flatMap { previous in
            previous.samples.flatMap { samples in
                previous.instances.map {
                    (
                        prepared: previous, floats: UnsafePointer(samples.contents().assumingMemoryBound(to: Float.self)),
                        instances: UnsafePointer($0.contents().assumingMemoryBound(to: PointInstance.self))
                    )
                }
            }
        }
        var next = 0
        var motions: [OrbitMotion?] = []
        motions.reserveCapacity(satellites.count)
        var windows: [StencilWindow] = []
        windows.reserveCapacity(satellites.count)
        for (index, satellite) in satellites.enumerated() {
            let trajectory = satellite.trajectory
            let start = next
            let count = trajectory.positions.count
            var mayStep: Bool
            if let old, let was = samePlaces ? index : old.prepared.indexByID[satellite.id], old.prepared.satellites[was].trajectory.hasSamples(of: trajectory) {
                let instance = old.instances[was]
                (floats + 3 * start).update(from: old.floats + 3 * Int(instance.sampleStart), count: 3 * count)
                var motion = old.prepared.motions[was]
                motion?.hasCone = satellite.footprint != nil
                motions.append(motion)
                windows.append(old.prepared.windows[was])
                mayStep = instance.mayStep != 0
                next += count
            } else {
                var radii = (lowest: Double.infinity, highest: 0.0)
                var farthestStep = 0.0
                var previous: SIMD3<Double>?
                for position in trajectory.positions {
                    floats[3 * next] = Float(position.x)
                    floats[3 * next + 1] = Float(position.y)
                    floats[3 * next + 2] = Float(position.z)
                    let radius = (position.x * position.x + position.y * position.y + position.z * position.z).squareRoot()
                    if radius.isFinite {
                        radii = (min(radii.lowest, radius), max(radii.highest, radius))
                        if let previous {
                            farthestStep = max(farthestStep, distance(previous, position))
                        }
                        previous = position
                    } else {
                        previous = nil
                    }
                    next += 1
                }
                motions.append(
                    OrbitMotion(
                        lowest: radii.lowest, highest: radii.highest, farthestStep: farthestStep, step: trajectory.stepMilliseconds / 1000,
                        hasCone: satellite.footprint != nil))
                windows.append(StencilWindow(trajectory))
                mayStep = Self.mayStep(lowest: radii.lowest, highest: radii.highest)
            }
            instanceList[index] = PointInstance(
                color: satellite.color, sampleStart: UInt32(start), sampleCount: UInt32(count), stepSeconds: Float(trajectory.stepMilliseconds / 1000),
                mayStep: mayStep ? 1 : 0)
        }
        self.samples = samples
        self.instances = instances
        self.motions = motions
        self.windows = windows
        let coneList = satellites.enumerated().compactMap { index, satellite in
            satellite.footprint.map { ConeInstance(satellite: UInt32(index), halfAngle: Float($0.coneHalfAngleDegrees * .pi / 180)) }
        }
        cones =
            coneList.isEmpty
            ? nil
            : device.makeBuffer(copying: coneList).map { ($0, coneList.count) }
        labels = labelScale.flatMap { scale in
            if let previous, let labels = previous.labels, previous.labelScale == scale, previous.satellites.map(\.name) == satellites.map(\.name) {
                return labels
            }
            return LabelText(names: satellites.map(\.name), scale: scale, device: device)
        }
        self.labelScale = labels == nil ? nil : labelScale
    }

    /// The same, with labels.
    func labelled(scale: Double, device: MTLDevice) -> PreparedSatellites {
        var copy = self
        copy.labels = LabelText(names: satellites.map(\.name), scale: scale, device: device)
        copy.labelScale = copy.labels == nil ? nil : scale
        return copy
    }
}

/// The satellites' samples on the GPU, and each frame's stencils for them.
@MainActor
final class SatellitePoints {
    private(set) var prepared: PreparedSatellites?
    /// Counts the installs, so what is kept per satellite knows to start over.
    private(set) var generation = 0
    private var indexByID: [String: Int] { prepared?.indexByID ?? [:] }

    var satellites: [PointSatellite] { prepared?.satellites ?? [] }
    var count: Int { satellites.count }

    func install(_ prepared: PreparedSatellites) {
        self.prepared = prepared
        generation += 1
    }

    /// The installed satellites with their labels: the same satellites, so what is
    /// kept per satellite stands.
    func installLabels(_ labelled: PreparedSatellites) {
        prepared = labelled
    }

    /// Where each satellite's stencil sits at this instant, written into `buffer`.
    /// A satellite outside its window, or past a refused node, is hidden until
    /// the next refill.
    func writeFrames(at epochMilliseconds: Double, into buffer: MTLBuffer) {
        guard let prepared else {
            return
        }
        Self.writeFrames(
            prepared.windows, satellites: prepared.satellites, at: epochMilliseconds,
            into: buffer.contents().bindMemory(to: PointFrame.self, capacity: prepared.windows.count))
    }

    /// Off the main actor's isolation: in it, Swift checked it was on the main
    /// actor on every turn of this loop, 1.3 ms a frame with 16,000 satellites on
    /// an iPad mini.
    private nonisolated static func writeFrames(
        _ windows: [StencilWindow], satellites: [PointSatellite], at epochMilliseconds: Double, into frames: UnsafeMutablePointer<PointFrame>
    ) {
        for index in windows.indices {
            let window = windows[index]
            // Only a window with a refused node reads its trajectory.
            let stencil =
                window.isComplete
                ? SampledTrajectory.stencil(at: epochMilliseconds, anchor: window.anchor, step: window.step, firstIndex: window.firstIndex, count: window.count)
                : satellites[index].trajectory.stencil(at: epochMilliseconds)
            frames[index] = stencil.map { PointFrame(stencilStart: UInt32($0.start), offset: Float($0.offset)) } ?? PointFrame(stencilStart: 0, offset: -1)
        }
    }

    func satellite(_ id: String) -> PointSatellite? {
        indexByID[id].map { satellites[$0] }
    }

    /// A satellite's place in the buffers the shaders index.
    func index(of id: String) -> Int? {
        indexByID[id]
    }

    /// Where a satellite is, by the same interpolation the shader does.
    func position(of id: String, at epochMilliseconds: Double) -> SIMD3<Double>? {
        indexByID[id].flatMap { satellites[$0].trajectory.position(at: epochMilliseconds) }
    }

    /// What a drawn frame's queries read of the satellites installed.
    var installed: InstalledSatellites {
        InstalledSatellites(satellites: satellites, indexByID: indexByID, generation: generation)
    }
}

/// The satellites installed, as a drawn frame's queries read them: the arrays
/// shared with `SatellitePoints`, not copied.
struct InstalledSatellites: DrawnSatellites {
    let satellites: [PointSatellite]
    let indexByID: [String: Int]
    let generation: Int

    var count: Int { satellites.count }

    func id(at index: Int) -> String { satellites[index].id }

    func name(at index: Int) -> String { satellites[index].name }

    func position(at index: Int, time: Double) -> SIMD3<Double>? {
        satellites[index].trajectory.position(at: time)
    }

    func index(of id: String) -> Int? { indexByID[id] }
}
