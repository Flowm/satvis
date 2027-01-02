import Foundation
import MetalKit
import SatvisCore
import simd

public enum RendererError: Error {
    case noDevice
    case missingShader(String)
    case missingFunction(String)
}

/// Compiles Shaders/*.msl. At run time rather than at build time, so that neither
/// the build nor CI needs Xcode's separately downloaded Metal toolchain.
enum ShaderLibrary {
    /// The models' shaders and what they call, which the close-up compiles alone.
    /// In order: `Models` calls `Tonemap`.
    static let models = ["Common", "Tonemap", "Models"]
    static let files = ["Common", "Sky", "Globe", "Surface", "Points", "Lines", "Labels", "Stations", "Footprints", "Map", "Granules"] + models.dropFirst()

    /// The shaders compiled twice: safe math for the vertex functions that place a
    /// satellite, where fast math may regroup the high/low subtraction from the
    /// camera, and fast math for the rest: the fragment functions, which only
    /// shade, and the globe's and the sky's vertex functions, which need no split
    /// (the globe's tiles are drawn relative to their centres). On an iPad mini
    /// safe math made the star background alone 5.6 ms a frame, 0 with fast math,
    /// and the atmosphere's per-vertex scattering 2.8 ms.
    struct Libraries {
        let precise: MTLLibrary
        let fast: MTLLibrary
    }

    static func make(device: MTLDevice) async throws -> Libraries {
        let source = try source(files)
        func options(_ mode: MTLMathMode) -> MTLCompileOptions {
            let options = MTLCompileOptions()
            options.mathMode = mode
            return options
        }
        return Libraries(
            precise: try await device.makeLibrary(source: source, options: options(.safe)),
            fast: try await device.makeLibrary(source: source, options: options(.fast)))
    }

    /// Only `files`, with fast math throughout: for a pass that places nothing by a
    /// high/low split, as the info panel's close-up draws its model at the origin.
    static func makeFast(device: MTLDevice, files: [String]) async throws -> MTLLibrary {
        let options = MTLCompileOptions()
        options.mathMode = .fast
        return try await device.makeLibrary(source: try source(files), options: options)
    }

    static func source(_ files: [String]) throws -> String {
        try files.map { name in
            guard let url = Bundle.module.url(forResource: name, withExtension: "msl", subdirectory: "Shaders") else {
                throw RendererError.missingShader(name)
            }
            return try String(contentsOf: url, encoding: .utf8)
        }.joined(separator: "\n")
    }
}

/// Draws the globe, the sky around it, the ground stations on it and the
/// satellites over it, for one MTKView.
@MainActor
public final class GlobeRenderer: NSObject, MTKViewDelegate {
    /// The cameras, their flights and what the gestures steer.
    private var rig = CameraRig()
    /// Which camera the view is seen through (`CameraRig`).
    var cameraMode: CameraMode { rig.cameraMode }
    /// The sky view's camera, while it is on the ground.
    public var skyCamera: SkyCamera? { rig.skyCamera }
    var components: SatelliteComponents = [.point, .label] {
        didSet {
            keepModelsInUse()
            pacer.needsDraw = true
            if !components.contains(.model) {
                placer.reset()
            }
            // Next turn, once a set handed over with these components is installed:
            // labelling the set going out, all 16,893 active, took a core for a whole scene.
            Task { labelIfShown() }
        }
    }
    /// What the free camera holds still in. Tracking keeps the satellite's own
    /// frame, and the sky view the observer's, so it waits while either is up:
    /// the free camera does not turn meanwhile.
    var cameraFrame: CameraFrame {
        get { rig.cameraFrame }
        set {
            rig.cameraFrame = newValue
            pacer.needsDraw = true
        }
    }
    /// In the sky view, how the satellites that cannot be seen are drawn (ADR 0010).
    var unseen = UnseenMode.dim {
        didSet {
            pacer.needsDraw = true
        }
    }
    /// The camera whose picture the sky view is drawn over, while it is shown
    /// (ADR 0013): the view is then clear where the scene leaves the sky, the
    /// ground hides what is behind it without hiding the picture, and the field of
    /// view is the camera's.
    var passthrough: CameraLens? {
        get { rig.passthrough }
        set {
            rig.passthrough = newValue
            pacer.needsDraw = true
        }
    }
    /// The instant to draw `ahead` seconds from now, in UTC milliseconds since
    /// 1970: a frame is drawn for when it will be shown (`FramePresentation`).
    var clock: (_ ahead: Double) -> Double = wallClock {
        didSet { pacer.needsDraw = true }
    }

    /// The satellites whose own granule layer is on: tracking one chases its swath
    /// (ADR 0023).
    var chasing: Set<String> = [] {
        didSet {
            if case .tracking(let id) = cameraMode, chasing.contains(id) != chasesTracked {
                track(id, animated: !Self.reducesMotion)
            }
        }
    }
    /// Whether what is tracked was tracked into the chase.
    private var chasesTracked = false
    /// A broadcast waiting for its satellite (`startBroadcast`).
    private var pendingBroadcast: PendingBroadcast?

    /// Whether the user asked for less motion, which cuts the flights the renderer
    /// starts by itself, and the app's.
    public static var reducesMotion: Bool {
        #if canImport(UIKit)
            UIAccessibility.isReduceMotionEnabled
        #else
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }

    /// The device's own clock, for `clock`.
    static let wallClock: @Sendable (_ ahead: Double) -> Double = { (Date().timeIntervalSince1970 + $0) * 1000 }

    private nonisolated let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipelines: ScenePipelines
    private let overlay: GroundOverlay
    /// The granules replayed behind the clock, and the ground track fans.
    private let granules: GranuleFills
    let surface: Surface
    private var imagery: MTLTexture?
    private var stars: MTLTexture?
    private var decodingStars: Task<Void, Never>?
    private var hdr: MTLTexture?
    private var depth: MTLTexture?
    /// Setting the names of satellites prepared unlabelled (`labelIfShown`).
    private var isLabelling = false
    let points = SatellitePoints()
    let models: SatelliteModels
    private var placer = ModelPlacer()
    private var pacer = FramePacer()
    private var stations: [StationMarker] = []
    private var links = StationLinks()
    private var pin: MTLTexture?
    /// The screen's pixels per point, which the labels are drawn at.
    private nonisolated let screenScale: Double
    /// The drawable's pixels per point: the screen's, or fewer at a lower pixel
    /// ratio (`pixelratio`). Whatever is sized in points on the screen is drawn by it.
    private var pixelScale: Double
    /// What the last frame was drawn from, which taps and the sky view's
    /// instruments are answered from.
    private(set) var lastFrame: DrawnFrame?
    /// What the sky view's instruments worked out, kept between frames.
    var skyCache = SkyCache()
    private let meter = FrameMeter()
    private let loop: FrameLoop
    private let faults = GPUFaults()
    /// The pictures asked of the next frame, for bookmarks.
    private let snapshots = SnapshotRequests()

    /// Called with the first frame the GPU fails of each kind, which it logs.
    var onGPUFault: (@MainActor @Sendable (GPUFault) -> Void)? {
        get { faults.onFault }
        set { faults.onFault = newValue }
    }

    /// Who measures the frames: the performance panel, the benchmark. Nothing is
    /// timed while no one does, and measuring never changes how frames are paced.
    private var measurers: Set<String> = []

    /// Whether frames are measured.
    var measuresFrames: Bool { !measurers.isEmpty }

    /// Measures frames for `user`, or stops once its last user does.
    public func measureFrames(_ on: Bool, for user: String) {
        let was = measuresFrames
        if on {
            measurers.insert(user)
        } else {
            measurers.remove(user)
        }
        if measuresFrames != was {
            meter.reset()
        }
    }

    /// Draws every frame, for a benchmark step measured unpaced; otherwise frames
    /// are paced as anywhere else in the app.
    public var drawsEveryFrame = false

    /// The last frame of the other projection, fading out over the frames since
    /// the change.
    private var fade: ProjectionFade
    /// Counts what came in for the tiles, the models, the ground tracks and the
    /// granules, each counting up alone.
    private var contentRevision: Int { surface.revision + models.revision + overlay.revision + granules.revision }
    /// The frames' averages over the last half second, while measured.
    public var frameStats: FrameStats? { measuresFrames ? meter.stats : nil }

    /// The frames drawn over the last `recentWindow`, oldest first, while measured.
    public var recentFrames: [MeteredFrame] { measuresFrames ? meter.recentFrames : [] }

    /// How far back `recentFrames` reaches, in seconds.
    public static let recentWindow = FrameMeter.graphWindow

    /// Records every frame until `stopRecordingFrames`, measuring meanwhile.
    public func startRecordingFrames() {
        measureFrames(true, for: "recording")
        meter.startRecording(at: ProcessInfo.processInfo.systemUptime)
    }

    public func stopRecordingFrames() -> FrameRecording {
        defer { measureFrames(false, for: "recording") }
        return meter.stopRecording(at: ProcessInfo.processInfo.systemUptime)
    }

    /// Lets go of what is kept only for later: the surface's tiles and terrain
    /// out of view, and its decoded sources. For iOS's memory warning, and as the
    /// app leaves the foreground.
    public func trimMemory() {
        surface.trim()
        pacer.needsDraw = true
    }

    /// What the Metal device holds for the app, in megabytes.
    public var gpuMemoryMegabytes: Int { device.currentAllocatedSize / 1_048_576 }

    /// Satellites handed to the renderer, drawn or not.
    public var satelliteCount: Int { points.count }
    /// How many of those draw a sensor cone, and how many a 3D model.
    public var conesAndModels: (cones: Int, models: Int) { (points.prepared?.cones?.count ?? 0, points.prepared?.modelled.count ?? 0) }

    /// The size the last frame was drawn at, in pixels.
    public var drawableSize: CGSize? { lastFrame.map { CGSize(width: $0.size.x, height: $0.size.y) } }

    /// Compiles the shaders, which takes a second or two, without holding up the
    /// main thread, then takes over drawing the view. `naturalEarth` is the folder
    /// of the Natural Earth II tiles the app ships (`Textures.naturalEarth(at:)`).
    /// `screenScale` is for a view laid out smaller and scaled up, whose points cover more
    /// of the screen's pixels than the display's scale says; nil for that scale.
    public static func make(view: MTKView, naturalEarth: URL?, screenScale: Double? = nil) async throws -> GlobeRenderer {
        guard let device = view.device ?? MTLCreateSystemDefaultDevice() else {
            throw RendererError.noDevice
        }
        return try GlobeRenderer(view: view, device: device, libraries: try await ShaderLibrary.make(device: device), naturalEarth: naturalEarth, screenScale: screenScale)
    }

    private init(view: MTKView, device: MTLDevice, libraries: ShaderLibrary.Libraries, naturalEarth: URL?, screenScale: Double?) throws {
        guard let queue = device.makeCommandQueue() else {
            throw RendererError.noDevice
        }
        self.device = device
        self.queue = queue
        view.device = device
        view.colorPixelFormat = ScenePipelines.screenFormat
        view.depthStencilPixelFormat = .invalid
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        pipelines = try ScenePipelines(device: device, libraries: libraries, viewFormat: view.colorPixelFormat)
        fade = ProjectionFade(pipeline: pipelines.fadePipeline)
        guard let overlay = GroundOverlay(device: device) else {
            throw RendererError.noDevice
        }
        self.overlay = overlay
        granules = GranuleFills(device: device, queue: queue)
        surface = try Surface(device: device, library: libraries.precise, site: URL(string: "https://satvis.space/")!)
        models = SatelliteModels(device: device)
        loop = FrameLoop(queue: queue, faults: faults)
        let scale = screenScale ?? Double(view.contentScaleFactorForPoints)
        self.screenScale = scale
        pixelScale = scale
        pin = Textures.texture2D(StationPin.bitmap(), device: device, queue: queue)
        super.init()
        view.delegate = self
        mtkView(view, drawableSizeWillChange: view.drawableSize)
        loadTextures(naturalEarth: naturalEarth)
    }

    /// Decodes off the main thread; the globe is not drawn until it lands.
    private func loadTextures(naturalEarth: URL?) {
        Task.detached(priority: .userInitiated) {
            let imagery = naturalEarth.flatMap(Textures.naturalEarth(at:))
            await MainActor.run {
                self.imagery = imagery.flatMap { Textures.texture2D($0, device: self.device, queue: self.queue) }
                self.pacer.needsDraw = true
            }
        }
    }

    /// The star map behind everything: six encoded square faces in the order
    /// +X, −X, +Y, −Y, +Z, −Z, oriented as a CesiumJS sky box is. The sky is black
    /// until it is set.
    func setStarMap(faces: [Data]) {
        decodingStars?.cancel()
        decodingStars = Task.detached(priority: .utility) {
            let bitmaps = Textures.cubeFaces(faces)
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.stars = bitmaps.flatMap { Textures.textureCube($0, device: self.device, queue: self.queue) }
                self.pacer.needsDraw = true
            }
        }
    }

    /// Packs satellites for drawing, off the main thread, from what the set drawn
    /// now has packed of them. Hand the result to `setSatellites`. Unlabelled, it
    /// sets no names: tens of milliseconds for 16,000.
    nonisolated func prepare(_ satellites: [PointSatellite], labelled: Bool) async -> PreparedSatellites {
        let device = device
        let scale = screenScale
        let previous = await MainActor.run { points.prepared }
        return await Task.detached(priority: .userInitiated) {
            PreparedSatellites(satellites, device: device, labelScale: labelled ? scale : nil, reusing: previous)
        }.value
    }

    func setSatellites(_ prepared: PreparedSatellites) {
        placer.keep(prepared)
        points.install(prepared)
        keepModelsInUse()
        labelIfShown()
        overlay.isStale = true
        pacer.needsDraw = true
    }

    /// Sets the names of satellites prepared unlabelled, once labels are shown.
    private func labelIfShown() {
        guard components.contains(.label), let prepared = points.prepared, prepared.labels == nil, !prepared.satellites.isEmpty, !isLabelling else {
            return
        }
        isLabelling = true
        let generation = points.generation
        let (device, scale) = (device, screenScale)
        Task {
            let labelled = await Task.detached(priority: .userInitiated) { prepared.labelled(scale: scale, device: device) }.value
            isLabelling = false
            if points.generation == generation {
                points.installLabels(labelled)
                pacer.needsDraw = true
            } else {
                labelIfShown()
            }
        }
    }

    /// Keeps only the models of the satellites drawn with theirs.
    private func keepModelsInUse() {
        guard components.contains(.model), let prepared = points.prepared else {
            models.keep(only: [])
            return
        }
        // Every level's file: one asked for later is dropped on arrival unless kept.
        models.keep(only: Set(prepared.modelled.flatMap { prepared.satellites[$0].model?.files ?? [] }))
    }

    /// The base map, and the site the shipped one's finer levels come from.
    func setImagery(_ layer: BaseLayer, site: URL) {
        surface.setLayer(layer, site: site)
        pacer.needsDraw = true
    }

    /// The instrument imagery over the base map, the last on top (ADR 0020).
    func setInstrumentImagery(_ overlays: [ImageryOverlay]) {
        surface.setOverlays(overlays)
        pacer.needsDraw = true
    }

    /// The granules to draw (ADR 0023), and the satellites whose ground track fan is
    /// drawn with the component off: those a drawn granule layer follows.
    func setGranules(_ granules: [GranuleDrawing], fans: Set<String>) {
        self.granules.set(granules, fans: fans)
        pacer.needsDraw = true
    }

    /// Whether the globe follows Re:Earth's terrain, the sky view's ground too.
    /// Off by default, as on the web.
    func setTerrain(_ enabled: Bool) {
        surface.setTerrain(enabled)
        pacer.needsDraw = true
    }

    /// Stands on the ground at the camera's observer and looks up from there,
    /// over the terrain, which the horizon and the eye's height need. `animated`
    /// flies there; without it, as reduced motion asks, the camera cuts.
    func enterSky(_ camera: SkyCamera, animated: Bool) {
        pendingBroadcast = nil
        rig.enterSky(camera, animated: animated, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Back to the globe camera, by the flight in played backwards.
    func leaveSky(animated: Bool) {
        rig.leaveSky(animated: animated, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Whether the sky view has landed, and what is on screen is what it aims at.
    /// Its instruments and its gestures wait for this.
    public var isSkySettled: Bool {
        rig.isSkySettled
    }

    /// The device's attitude, in the observer's east, north and up, while the
    /// compass aims the sky view.
    public func setSkyAttitude(_ attitude: simd_quatd) {
        rig.setSkyAttitude(attitude)
    }

    /// Levels the sky view where it is looking, as handing the aim back to a
    /// finger does (ADR 0004).
    public func levelSky() {
        rig.levelSky()
    }

    /// Called with where the sky view's observer stands once a walk has come to rest.
    var onSkyWalk: (@MainActor @Sendable (GeoCoordinate) -> Void)?

    /// A key down for the sky view's walk (`SkyWalk.press`): `sprint` with Shift, `shortcut`
    /// with Control, Option or Command. False outside the sky view.
    public func pressWalkKey(_ key: SkyWalk.Key?, sprint: Bool, shortcut: Bool) -> Bool {
        rig.pressWalkKey(key, sprint: sprint, shortcut: shortcut)
    }

    /// A key up for the sky view's walk (`SkyWalk.release`).
    public func releaseWalkKey(_ key: SkyWalk.Key?, sprint: Bool) {
        rig.releaseWalkKey(key, sprint: sprint)
    }

    /// Every key of the walk let go, as when the keyboard goes elsewhere.
    public func releaseWalkKeys() {
        rig.releaseWalkKeys()
    }

    /// What fetches a 3D model's bytes by its path under /data/models/; models
    /// are not drawn without one.
    var modelLoader: (@Sendable (String) async -> Data?)? {
        get { models.loader }
        set { models.loader = newValue }
    }

    /// What fetches a map tile's bytes; tiles are not fetched without one.
    var tileLoader: (@Sendable (TileRequest) async -> Data?)? {
        get { surface.loader }
        set { surface.loader = newValue }
    }

    /// The ground stations to stand pins on.
    func setStations(_ stations: [StationMarker]) {
        self.stations = stations
        pacer.needsDraw = true
    }

    /// The ground station links, each drawn while its pass lasts and the component
    /// is on.
    func setLinks(_ links: [StationLink]) {
        self.links = StationLinks(links)
        pacer.needsDraw = true
    }

    /// Follows a satellite or a ground station from where the web app's tracking
    /// view opens.
    /// Follows what has this id. `animated` flies there from where the camera
    /// is, as the web app's Track button does; a link or a double tap cuts.
    func track(_ id: String, animated: Bool) {
        pendingBroadcast = nil
        chasesTracked = chasing.contains(id)
        rig.track(id, animated: animated, uptime: ProcessInfo.processInfo.systemUptime, model: { self.trackedModel($0) })
    }

    /// How the tracked satellite's 3D model can be framed: a model not loaded yet
    /// is asked for.
    private func trackedModel(_ id: String) -> TrackedModel {
        guard let satellite = points.satellite(id) else {
            return .notDrawn
        }
        if chasesTracked {
            // A low orbit's height where it has no place, as the web app's.
            let altitude = points.position(of: id, at: clock(0)).map { geodeticPosition($0).height } ?? 800_000
            return .chase(.chase(swathKm: Self.swathKm(satellite), altitude: altitude))
        }
        guard components.contains(.model), let model = satellite.model else {
            return .noModel
        }
        // Framed by what is drawn: a copy, until the file it switches to has loaded.
        let level = min(placer.levels[id] ?? model.lods.count, model.lods.count)
        return models.model(model.files[level]).map { .loaded(radius: Double($0.radius)) } ?? .loading
    }

    /// Lets go, and goes back to the view tracking began from, as the web app
    /// does: the free camera is kept while tracking, through switches from one
    /// satellite to another. `animated` flies back.
    func stopTracking(animated: Bool) {
        rig.stopTracking(animated: animated, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Across a satellite's swath, both sides of its track: the web app's 200 km
    /// where its record carries none.
    private static func swathKm(_ satellite: PointSatellite) -> Double {
        let swath = satellite.footprint?.swath ?? .default
        return swath.starboardKm + swath.portKm
    }

    /// Holds the camera beyond `station` from the satellite's ground track, turning to
    /// keep it in view (ADR 0023); `animated` swings in. Until the satellite is drawn with
    /// a place at the clock the camera stays, for up to `PendingBroadcast.wait`, then
    /// flies to `fallback`, as it does at once in the sky view or on the map. Runs until
    /// `stopBroadcast`, a gesture, tracking, the sky view or a change of projection.
    func startBroadcast(satellite: String, station: GroundPoint, fallback: CameraView, animated: Bool) {
        let pending = PendingBroadcast(
            satellite: satellite, station: station, fallback: fallback, animated: animated, start: ProcessInfo.processInfo.systemUptime)
        pendingBroadcast = nil
        guard rig.canBroadcast else {
            fly(to: fallback, animated: animated)
            return
        }
        if !beginBroadcast(pending) {
            pendingBroadcast = pending
            pacer.needsDraw = true
        }
    }

    /// Starts `pending`'s broadcast if its satellite is drawn with a place at the clock.
    private func beginBroadcast(_ pending: PendingBroadcast) -> Bool {
        guard let drawn = points.satellite(pending.satellite),
            let camera = BroadcastCamera(
                satellite: pending.satellite, station: pending.station, swathKm: Self.swathKm(drawn), now: clock(0),
                position: { self.points.position(of: pending.satellite, at: $0) })
        else {
            return false
        }
        pacer.needsDraw = true
        return rig.startBroadcast(camera, animated: pending.animated, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Starts the waiting broadcast, or flies to its fallback once it has waited too long.
    private func settlePendingBroadcast(uptime: Double) {
        guard let pending = pendingBroadcast else {
            return
        }
        if beginBroadcast(pending) {
            pendingBroadcast = nil
        } else if pending.hasLapsed(at: uptime) {
            fly(to: pending.fallback, animated: pending.animated)
        } else {
            pacer.needsDraw = true
        }
    }

    /// Ends the broadcast, the free camera taking over its view, and drops one still waiting.
    func stopBroadcast() {
        pendingBroadcast = nil
        guard rig.isBroadcasting else {
            return
        }
        rig.stopBroadcast(animated: !Self.reducesMotion, uptime: ProcessInfo.processInfo.systemUptime)
        pacer.needsDraw = true
    }

    /// The view for `fly(to:)` (`CameraRig.currentView`); nil before the view has a size.
    func currentView() -> CameraView? {
        rig.currentView()
    }

    /// Flies to `view`, letting go of what is followed and ending any broadcast, over
    /// two seconds; without `animated`, as reduced motion asks, the camera cuts. Not
    /// in the sky view.
    func fly(to view: CameraView, animated: Bool) {
        pendingBroadcast = nil
        rig.fly(to: view, animated: animated, uptime: ProcessInfo.processInfo.systemUptime)
        pacer.needsDraw = true
    }

    /// Back to where the app opens, letting go of what is followed. `animated`
    /// flies there; without it, as reduced motion asks, the camera cuts. Not
    /// from the sky view, which `leaveSky` leaves first.
    func flyHome(animated: Bool) {
        pendingBroadcast = nil
        rig.flyHome(animated: animated, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Draws the globe as a globe or as the flat map, keeping the place in sight.
    /// `animated` fades the one into the other; without it, as reduced motion
    /// asks, it cuts.
    func setProjection(_ projection: GlobeProjection, animated: Bool) {
        pendingBroadcast = nil
        rig.setProjection(projection, animated: animated)
        pacer.needsDraw = true
    }

    /// A drag of `points` on a view of `size` points: moves the free camera over
    /// the globe, circles what is followed, or turns the sky view.
    public func drag(by points: SIMD2<Double>, viewSize size: CGSize) {
        stopBroadcast()
        rig.drag(by: points, viewSize: size, groundHeight: surface.groundHeight)
    }

    /// A pinch: nearer for a scale above 1.
    public func zoom(by scale: Double) {
        stopBroadcast()
        rig.zoom(by: scale, groundHeight: surface.groundHeight)
    }

    /// A twist, in radians.
    public func rotate(by radians: Double) {
        stopBroadcast()
        rig.rotate(by: radians, groundHeight: surface.groundHeight)
    }

    /// Whether two fingers tilt the camera rather than move it (`CameraRig.canTilt`).
    public var takesTilt: Bool { rig.canTilt }

    /// A tilt in radians towards the horizon (`TiltGesture`), for the free camera alone.
    public func tilt(by radians: Double) {
        guard takesTilt else {
            return
        }
        stopBroadcast()
        rig.tilt(by: radians, groundHeight: surface.groundHeight)
    }

    private func position(of id: String, at time: Double) -> SIMD3<Double>? {
        points.position(of: id, at: time) ?? stations.first { $0.id == id }?.position
    }

    /// The ground station or satellite drawn nearest a point on the view, within a
    /// fingertip of it and not behind the Earth (`DrawnFrame.entity`), nor hidden
    /// from the sky view as one that cannot be seen.
    public func entity(at point: CGPoint, viewSize: CGSize) -> String? {
        guard let lastFrame else {
            return nil
        }
        let judgement = isSkySettled && unseen == .hide ? skyCamera.map { SkyJudgement(camera: $0, at: lastFrame.time, unseen: unseen) } : nil
        return lastFrame.entity(
            at: point, viewSize: viewSize, stations: stations, satellites: points.installed, components: components,
            labels: points.prepared?.labels?.sizes,
            hidden: { position in judgement.map { $0.opacity(of: position, from: lastFrame.eye) == 0 } ?? false })
    }

    /// Where on the ellipsoid a point on the view lands; nil off the globe.
    public func groundPoint(at point: CGPoint, viewSize: CGSize) -> GeoCoordinate? {
        lastFrame?.groundPoint(at: point, viewSize: viewSize)
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard size.width > 0, size.height > 0 else {
            return
        }
        if view.bounds.width > 0 {
            pixelScale = Double(size.width / view.bounds.width)
        }
        func target(_ format: MTLPixelFormat) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Int(size.width), height: Int(size.height), mipmapped: false)
            // In tile memory alone where the tonemap reads it there.
            if pipelines.tonemapTilePipeline != nil {
                descriptor.usage = .renderTarget
                descriptor.storageMode = .memoryless
            } else {
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .private
            }
            return device.makeTexture(descriptor: descriptor)
        }
        hdr = target(ScenePipelines.hdrFormat)
        depth = target(ScenePipelines.depthFormat)
        // In the whole pixels the frames are drawn at.
        if let hdr {
            rig.resize(aspectRatio: Double(hdr.width) / Double(hdr.height))
        }
        pacer.needsDraw = true
    }

    /// The next frame as a JPEG `width` pixels across, for a bookmark's card; nil
    /// where none comes within two seconds, as in the background.
    public func snapshot(width: Int) async -> Data? {
        await snapshots.next(width: width)
    }

    #if os(macOS)
        /// The globe's window, whose screen sets the frame rate: a Mac's displays
        /// each have their own, and the window moves between them.
        public static weak var window: NSWindow?
    #endif

    /// The most frames a second the screen shows: on a Mac, the screen the globe's
    /// window is on, read again each time.
    public static var displayMaximumFramesPerSecond: Int {
        #if canImport(UIKit)
            (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.maximumFramesPerSecond ?? 60
        #else
            (window?.screen ?? NSScreen.main)?.maximumFramesPerSecond ?? 60
        #endif
    }

    public func draw(in view: MTKView) {
        // A change of projection that fades draws one frame more of the old one,
        // and keeps it to fade from; one that does not shows the new at once.
        let keepsFrame = rig.drawnProjection != rig.shownProjection && rig.fadesProjection && lastFrame != nil
        if rig.drawnProjection != rig.shownProjection, !keepsFrame {
            rig.showProjection()
        }
        // A drawable can be read only from a view asked for readable ones, which
        // cannot keep them in tile memory: asked for one frame, and back after.
        view.framebufferOnly = !snapshots.isWaiting && !keepsFrame
        guard rig.orbitCamera != nil, let hdr, let depth else {
            return
        }
        let measuring = measuresFrames
        let started = ProcessInfo.processInfo.systemUptime
        // Flights and the clock as they stand when the frame is shown; drags as the
        // touches stand now.
        let shown = loop.predict(view, at: started, refresh: 1 / Double(Self.displayMaximumFramesPerSecond))
        let now = clock(shown - ProcessInfo.processInfo.systemUptime)
        let size = SIMD2(Double(hdr.width), Double(hdr.height))
        settlePendingBroadcast(uptime: shown)
        if let place = rig.stepWalk(uptime: shown) {
            onSkyWalk?(place)
        }
        let pose = rig.pose(
            uptime: shown, time: now, model: { self.trackedModel($0) },
            target: { self.position(of: $0, at: $1) }, groundHeight: surface.groundHeight)
        let paced = isPaced
        if components.contains(.groundStationLink) {
            links.advance(to: now)
        }
        guard let pose, mustDraw(pose: pose, time: now, size: size, paced: paced) else {
            if measuring {
                meter.skipped(cpuSeconds: ProcessInfo.processInfo.systemUptime - started, paced: paced)
            }
            return
        }
        guard let target = loop.begin(view) else {
            if measuring {
                meter.skipped(cpuSeconds: ProcessInfo.processInfo.systemUptime - started, paced: paced)
            }
            pacer.needsDraw = true
            return
        }
        let commands = target.commands
        let plan = prepareFrame(pose: pose, size: size, now: now, commands: commands)
        let fans = granules.fans(points: points, enabled: components.contains(.groundTrackFan))
        let scene = ScenePass(
            pipelines: pipelines, surface: surface, overlay: overlay, points: points, stars: stars, pin: pin, stations: stations, links: links.active,
            components: components, fans: (fans.buffer, fans.count), cameraMode: cameraMode,
            // Only once landed: the flight shows the globe from space.
            showsCamera: passthrough != nil && isSkySettled)
        scene.encode(plan, commands: commands, hdr: hdr, depth: depth, screen: target.drawable.texture)
        if pipelines.tonemapTilePipeline == nil {
            scene.encodeTonemapPass(commands, screen: target.screen, hdr: hdr)
        }
        if keepsFrame {
            keepFrame(target.drawable.texture, commands: commands, at: shown)
        } else {
            encodeFade(onto: target.drawable.texture, commands: commands, at: shown)
        }
        snapshots.encode(of: target.drawable, into: commands, device: device)
        let id = loop.commit(target, started: started, shown: shown, meter: measuring ? meter : nil)
        if measuring {
            let ended = ProcessInfo.processInfo.systemUptime
            meter.frame(
                cpuSeconds: target.cpu(from: started, to: ended), bufferWaitSeconds: target.waitedForBuffer,
                drawableWaitSeconds: target.waitedForDrawable, at: ended, satellites: points.count, paced: paced,
                displayRate: Double(Self.displayMaximumFramesPerSecond), id: id)
        }
    }

    /// Whether frames are paced, drawn only once something could have moved
    /// (`FramePacer`): not in the sky view, while tracking, or for a benchmark step
    /// measured unpaced.
    private var isPaced: Bool {
        !drawsEveryFrame && !snapshots.isWaiting && cameraMode == .orbit && !fade.isFading && rig.drawnProjection == rig.shownProjection
    }

    /// Whether the frame has to be drawn (`FramePacer`).
    private func mustDraw(pose: CameraPose, time: Double, size: SIMD2<Double>, paced: Bool) -> Bool {
        pacer.mustDraw(
            pose: pose, time: time, paced: paced, settled: surface.isSettled, content: contentRevision,
            pixelRate: {
                // A granule's fill follows its satellite's scan line, on the map too, where no fan is drawn.
                var fanned = granules.isEmpty ? [] : granules.sweepers(at: time, points: points)
                if pose.mapCamera == nil {
                    fanned.formUnion(granules.fans(points: points, enabled: components.contains(.groundTrackFan)).indices)
                }
                return FramePacer.pixelRate(points, components: components, links: links.active, fanned: fanned, pose: pose, time: time, size: size)
            },
            linkSpan: components.contains(.groundStationLink) ? links.span : -.infinity ..< .infinity)
    }

    /// The frame's uniforms and what it places, and the passes ahead of the
    /// scene's that it samples: the ground overlay and the tiles' textures.
    private func prepareFrame(pose: CameraPose, size: SIMD2<Double>, now: Double, commands: MTLCommandBuffer) -> FramePlan {
        // From the ground, once it has landed, as the instruments wait to.
        let judgement = isSkySettled ? skyCamera.map { SkyJudgement(camera: $0, at: now, unseen: unseen) } : nil
        var tracked: String?
        if case .tracking(let id) = cameraMode {
            tracked = id
        }
        let placements =
            components.contains(.model)
            ? placer.placements(
                of: points.prepared, models: models, pose: pose, size: size, pixelScale: pixelScale, now: now, tracked: tracked, judgement: judgement) : []
        let drawnFrame = DrawnFrame(
            pose: pose, size: size, time: now, modelWidths: Dictionary(placements.map { ($0.index, $0.points) }, uniquingKeysWith: max))
        lastFrame = drawnFrame
        var frame = uniforms(drawnFrame, pose: pose, judgement: judgement)
        if case .tracking(let id) = cameraMode, let index = points.index(of: id), let target = points.position(of: id, at: now) {
            frame.focus = Int32(index)
            frame.focusRelative = SIMD3<Float>(target - pose.position)
        }
        overlay.encode(commands, pipeline: pipelines.overlayPipeline, satellites: points.satellites, at: now, enabled: components.contains(.groundTrack), device: device)
        var surfaceTiles: [Surface.Tile] = []
        if let imagery {
            let view: Surface.SelectionView =
                if let map = pose.mapCamera {
                    .map(map, viewportPixels: size)
                } else {
                    .globe(
                        eye: pose.position, viewProjection: drawnFrame.viewProjection, viewportHeightPixels: size.y,
                        verticalFieldOfView: pose.verticalFieldOfView(aspectRatio: size.x / size.y), pixelsPerPoint: pixelScale)
                }
            let selection = surface.select(view)
            surface.encodeBakes(selection.bake, base: imagery, commands: commands)
            surfaceTiles = selection.draw.filter { $0.texture != nil }
        }
        let pointFrames = points.prepared?.samples != nil && points.prepared?.instances != nil ? pointFrames(at: now, models: placements) : nil
        return FramePlan(
            uniforms: frame, drawn: drawnFrame, placements: placements, surfaceTiles: surfaceTiles, pointFrames: pointFrames,
            granules: granules.frame(at: now, points: points))
    }

    /// Keeps the frame just drawn, the last of the old projection, to fade from,
    /// and draws the new one from the next frame on.
    private func keepFrame(_ drawable: MTLTexture, commands: MTLCommandBuffer, at uptime: Double) {
        rig.showProjection()
        pacer.needsDraw = true
        fade.keep(drawable, commands: commands, device: device, at: uptime)
    }

    /// The kept frame over the screen, fading out.
    private func encodeFade(onto screen: MTLTexture, commands: MTLCommandBuffer, at uptime: Double) {
        if fade.encode(onto: screen, commands: commands, at: uptime) {
            pacer.needsDraw = true
        }
    }

    /// This frame's stencils, and how wide each 3D model is drawn, in a buffer
    /// the GPU is not still reading.
    private func pointFrames(at now: Double, models: [ModelPlacement]) -> MTLBuffer? {
        let length = points.count * MemoryLayout<PointFrame>.stride
        guard length > 0 else {
            return nil
        }
        guard let buffer = loop.pointFrameBuffer(length: length, device: device) else {
            return nil
        }
        points.writeFrames(at: now, into: buffer)
        let frames = buffer.contents().bindMemory(to: PointFrame.self, capacity: points.count)
        for model in models where model.index < points.count {
            frames[model.index].modelPoints = Float(model.points)
        }
        return buffer
    }

    private func uniforms(_ drawn: DrawnFrame, pose: CameraPose, judgement: SkyJudgement?) -> FrameUniforms {
        let (viewProjection, size, now) = (drawn.viewProjection, drawn.size, drawn.time)
        let angle = greenwichHourAngle(epochMilliseconds: now)
        let (c, s) = (Float(cos(angle)), Float(sin(angle)))
        let position = pose.position
        let (high, low) = encode(position)
        return FrameUniforms(
            viewProjection: float4x4(viewProjection),
            inverseViewProjection: float4x4(viewProjection.inverse),
            fixedToTEME: simd_float3x3(columns: (SIMD3(c, s, 0), SIMD3(-s, c, 0), SIMD3(0, 0, 1))),
            cameraHigh: high,
            cameraLow: low,
            cameraPosition: SIMD3<Float>(position),
            sunDirection: SIMD3<Float>(Sun.directionFixed(epochMilliseconds: now)),
            viewportSize: SIMD2<Float>(size),
            eyeHeight: Float(heightAboveEllipsoid(pose.position)),
            // On the map, CesiumJS's camera distance in 2D, which the lighting fades by.
            cameraDistance: Float(pose.mapCamera?.lightingDistance ?? length(position)),
            pointSize: Float(6 * pixelScale),
            pixelScale: Float(pixelScale),
            unseenOpacity: judgement?.uniforms.unseenOpacity ?? 1,
            skyIsDark: judgement?.uniforms.skyIsDark ?? 0,
            mapCentre: pose.mapCamera.map { SIMD2<Float>(Float($0.longitude), Float($0.latitude)) } ?? SIMD2())
    }
}

extension MTLDevice {
    /// A new buffer holding a copy of `array`.
    func makeBuffer<Element>(copying array: [Element]) -> MTLBuffer? {
        array.withUnsafeBytes { makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
    }

    /// A sampler linear within a level, and between levels where `mipmapped`, of
    /// at most `anisotropy` samples, addressed `s` across and `t` down.
    func makeLinearSampler(mipmapped: Bool, anisotropy: Int = 1, s: MTLSamplerAddressMode, t: MTLSamplerAddressMode) -> MTLSamplerState? {
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = mipmapped ? .linear : .notMipmapped
        descriptor.maxAnisotropy = anisotropy
        descriptor.sAddressMode = s
        descriptor.tAddressMode = t
        return makeSamplerState(descriptor: descriptor)
    }
}

extension MTLLibrary {
    /// The function called `name`, or an error naming it.
    func function(_ name: String) throws -> MTLFunction {
        guard let function = makeFunction(name: name) else {
            throw RendererError.missingFunction(name)
        }
        return function
    }
}

extension MTLRenderPipelineColorAttachmentDescriptor {
    /// Source over: alpha-weighted, or as is for a premultiplied source.
    func blendOver(premultiplied: Bool = false) {
        isBlendingEnabled = true
        sourceRGBBlendFactor = premultiplied ? .one : .sourceAlpha
        destinationRGBBlendFactor = .oneMinusSourceAlpha
        sourceAlphaBlendFactor = .one
        destinationAlphaBlendFactor = .oneMinusSourceAlpha
    }
}

func float4x4(_ m: simd_double4x4) -> simd_float4x4 {
    simd_float4x4(columns: (SIMD4<Float>(m.columns.0), SIMD4<Float>(m.columns.1), SIMD4<Float>(m.columns.2), SIMD4<Float>(m.columns.3)))
}

extension MTKView {
    /// Pixels per point, on either platform.
    /// The screen's, whatever the view's pixel ratio is set to.
    fileprivate var contentScaleFactorForPoints: CGFloat {
        #if canImport(UIKit)
            traitCollection.displayScale > 0 ? traitCollection.displayScale : contentScaleFactor
        #else
            window?.backingScaleFactor ?? 2
        #endif
    }
}
