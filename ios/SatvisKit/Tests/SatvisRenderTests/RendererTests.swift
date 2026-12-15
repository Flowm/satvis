import Metal
import SatvisCore
import Testing
import simd

@testable import SatvisRender

@Suite struct RendererTests {
    // The shaders compile at run time, so this is where a mistake in them shows.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func compilesTheShaders() async throws {
        let libraries = try await ShaderLibrary.make(device: try #require(MTLCreateSystemDefaultDevice()))
        for name in [
            "fullscreenVertex", "skyBoxFragment", "skyAtmosphereVertex", "skyAtmosphereFragment", "globeVertex", "globeFragment", "pointVertex", "pointFragment",
            "lineVertex", "lineFragment", "labelVertex", "labelFragment", "stationVertex", "stationFragment", "linkVertex", "linkFragment", "overlayVertex", "overlayFragment",
            "coneVertex", "coneFragment", "coneRimVertex", "coneRimFragment", "modelVertex", "modelFragment",
            "modelOpaqueFragment", "tonemapFragment", "mapGlobeVertex", "mapGlobeFragment", "mapPointVertex", "mapLineVertex", "mapLabelVertex",
            "fadeFragment",
        ] {
            #expect(libraries.precise.makeFunction(name: name) != nil && libraries.fast.makeFunction(name: name) != nil, "\(name)")
        }
        // Where the GPU reads its own render targets, the tonemap runs in tile memory.
        let device = try #require(MTLCreateSystemDefaultDevice())
        if device.supportsFamily(.apple4) {
            #expect(libraries.fast.makeFunction(name: "tonemapTileFragment") != nil)
        }
    }

    // The globe's and the close-up's models share their pipelines: an opaque part
    // whose texture's alpha was below 1 let the info panel show through the
    // close-up, as the camera's picture did through the sky view.
    @MainActor
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func drawsOpaqueModelPartsWithFullCoverage() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let libraries = try await ShaderLibrary.make(device: device)
        let closeUp = try await ShaderLibrary.makeFast(device: device, files: ShaderLibrary.models)
        var uses = [(ModelCloseUp.targets, closeUp, closeUp), (ScenePipelines.modelTargets(tileTonemap: false), libraries.precise, libraries.fast)]
        if device.supportsFamily(.apple4) {
            uses.append((ScenePipelines.modelTargets(tileTonemap: true), libraries.precise, libraries.fast))
        }
        for (targets, vertex, fragment) in uses {
            let opaque = try ModelPipelines.descriptor(blended: false, vertex: vertex, fragment: fragment, targets: targets)
            let blended = try ModelPipelines.descriptor(blended: true, vertex: vertex, fragment: fragment, targets: targets)
            #expect(opaque.fragmentFunction?.name == "modelOpaqueFragment")
            #expect(!opaque.colorAttachments[0].isBlendingEnabled)
            #expect(blended.fragmentFunction?.name == "modelFragment")
            #expect(blended.colorAttachments[0].isBlendingEnabled)
            _ = try ModelPipelines(device: device, vertex: vertex, fragment: fragment, targets: targets)
        }
    }

    // A model reads its instance where `encodeParts` binds it, not from the
    // frame's uniforms the scene leaves bound at 1: zeros there would place
    // every vertex at the origin and draw nothing.
    @MainActor
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func drawsAModelThroughItsParts() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let model = try #require(await PreparedModel.prepare(try ModelAsset(glb: Fixtures.data("cube", ext: "glb")), device: device))
        let library = try await ShaderLibrary.makeFast(device: device, files: ShaderLibrary.models)
        let pipelines = try ModelPipelines(
            device: device, vertex: library, fragment: library, targets: ModelPipelines.Targets(color: .rgba8Unorm, depth: .depth32Float))
        let size = 16
        let pixels = try Self.drawn(model, pipeline: pipelines.opaque, size: size, device: device)
        #expect(pixels[4 * (size / 2 * size + size / 2) + 3] == 255)
        #expect(pixels[3] == 0)
    }

    /// The cube drawn by `pipeline` into a `size`-pixel square RGBA image, over
    /// a clear one, with zeros bound at the frame's uniforms.
    private static func drawn(_ model: PreparedModel, pipeline: MTLRenderPipelineState, size: Int, device: MTLDevice) throws -> [UInt8] {
        let colorDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false)
        colorDescriptor.usage = .renderTarget
        colorDescriptor.storageMode = .shared
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: size, height: size, mipmapped: false)
        depthDescriptor.usage = .renderTarget
        depthDescriptor.storageMode = .private
        let color = try #require(device.makeTexture(descriptor: colorDescriptor))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = device.makeTexture(descriptor: depthDescriptor)
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        let commands = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        var frame = [UInt8](repeating: 0, count: MemoryLayout<FrameUniforms>.stride)
        encoder.setVertexBytes(&frame, length: frame.count, index: 1)
        encoder.setFragmentBytes(&frame, length: frame.count, index: 1)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setRenderPipelineState(pipeline)
        // The cube, 2 m across about (0, 0, 1), into the middle half of the image.
        let toClip = float4x4(columns: (SIMD4(0.5, 0, 0, 0), SIMD4(0, 0.5, 0, 0), SIMD4(0, 0, 0.5, 0), SIMD4(0, 0, 0, 1)))
        let base = ModelInstance(
            modelViewProjection: toClip, rotation: matrix_identity_float3x3, modelToEye: matrix_identity_float4x4, baseColor: .one,
            sunDirection: SIMD3(0, 0, 1), hasTexture: 0, metallic: 0, roughness: 0, alphaCutoff: 0, opacity: 1)
        model.encodeParts(blended: false, wholeBlended: false, base: base, encoder: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: 4 * size * size)
        color.getBytes(&pixels, bytesPerRow: 4 * size, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return pixels
    }

    /// The web app's tiles, which the app target ships.
    static let naturalEarthTiles = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../data/imagery/NaturalEarthII").standardized

    @Test func loadsTheImagery() throws {
        let imagery = try #require(Textures.naturalEarth(at: Self.naturalEarthTiles))
        #expect((imagery.width, imagery.height) == (2048, 1024))
    }

    @Test func takesSixSquareFacesForTheSky() throws {
        let tiles = Self.naturalEarthTiles
        let square = try Data(contentsOf: tiles.appending(path: "2/0/0.webp"))
        #expect(Textures.cubeFaces(Array(repeating: square, count: 6))?.count == 6)
        #expect(Textures.cubeFaces(Array(repeating: square, count: 5)) == nil)
        #expect(Textures.cubeFaces(Array(repeating: Data("<html>".utf8), count: 6)) == nil)
    }

    // Metal reads these as its own structs; a mismatch draws garbage silently.
    @Test func matchesTheShaderLayouts() {
        #expect(MemoryLayout<FrameUniforms>.size == 304)
        #expect(MemoryLayout<GlobeVertex>.stride == 48)
        #expect(MemoryLayout<PointInstance>.stride == 32)
        #expect(MemoryLayout<PointFrame>.stride == 12)
        #expect(MemoryLayout<LabelGlyph>.stride == 48)
        #expect(MemoryLayout<StationInstance>.stride == 16)
        #expect(MemoryLayout<LinkInstance>.stride == 24)
        #expect(MemoryLayout<ModelVertex>.stride == 48)
        #expect(MemoryLayout<ModelInstance>.stride == 240)
    }

    // The draws' vertex counts follow these; a mismatch draws garbage, silently.
    @MainActor
    @Test func matchesTheShaderCounts() throws {
        func constant(_ name: String, in file: String) throws -> Int? {
            let match = try ShaderLibrary.source([file]).firstMatch(of: try Regex("constant int \(name) = ([0-9]+);"))
            return match.flatMap { Int($0.output[1].substring ?? "") }
        }
        #expect(try constant("lineNodes", in: "Lines") == ScenePass.lineNodes)
        #expect(try constant("coneSides", in: "Footprints") == ScenePass.coneSides)
        #expect(try constant("skyRingColumns", in: "Sky") == ScenePipelines.skyRingColumns)
        #expect(try constant("skyRingRows", in: "Sky") == ScenePipelines.skyRingRows)
    }

    // The way back from a tap on the globe to the place it touched.
    @Test func turnsAPointOnTheSurfaceBackIntoItsPlace() {
        for (latitude, longitude) in [(48.1351, 11.582), (-33.9249, 18.4241), (78.2232, -15.6267), (0.0, 180.0)] {
            let place = geodetic(fixedPosition(latitude: latitude, longitude: longitude))
            #expect(abs(place.latitude - latitude) < 1e-9)
            #expect(abs(place.longitude - longitude) < 1e-9 || abs(abs(place.longitude) - 180) < 1e-9)
        }
    }

    @Test func drawsThePin() {
        let pin = StationPin.bitmap()
        func alpha(_ x: Int, _ y: Int) -> UInt8 { pin.bytes[(y * pin.width + x) * 4 + 3] }
        // Opaque in its head, clear in the corners, its tip at the bottom centre.
        #expect(alpha(48, 40) == 255)
        #expect(alpha(2, 2) == 0)
        #expect(alpha(48, 86) > 0)
        #expect(alpha(20, 86) == 0)
    }

    @Test func keepsPrecisionInTheHighLowSplit() {
        let value = SIMD3<Double>(6_378_137.123, -1_234_567.891, 4_000_000.5)
        let (high, low) = encode(value)
        let rebuilt = SIMD3<Double>(high) + SIMD3<Double>(low)
        #expect(simd.distance(rebuilt, value) < 0.01)
    }

    // Past the 200 a name each would fit, and every glyph on the atlas, outline above
    // fill; each label's outlines, then its fills, label by label.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func setsEveryLabelFromOneGlyphAtlas() throws {
        let names = (0..<5000).map { "SATELLITE-\($0)" } + ["", "ДЕМОНСТРАТОР"]
        let device = try #require(MTLCreateSystemDefaultDevice())
        let text = try #require(LabelText(names: names, scale: 3, device: device))
        #expect(text.sizes.count == names.count)
        #expect(text.sizes.allSatisfy { $0.x > 0 && $0.y > 0 })
        #expect(text.sizes[0].x < text.sizes[4999].x)
        // A digit or letter a glyph each, "SATELLITE-" ten of them; the hyphen too; twice.
        #expect(text.glyphCount == 2 * (names.prefix(5000).reduce(0) { $0 + $1.count } + "ДЕМОНСТРАТОР".count))
        #expect(text.texture.height < 2048)
        let glyphs = try #require(text.glyphs).contents().bindMemory(to: LabelGlyph.self, capacity: text.glyphCount)
        let all = UnsafeBufferPointer(start: glyphs, count: text.glyphCount)
        #expect(all.allSatisfy { $0.uvRect.z <= 1 && $0.uvRect.w <= 0.5 && $0.rect.z > 0 })
        #expect(all.first?.satellite == 0 && all.last?.satellite == UInt32(names.count - 1))
        // Each name left to right.
        #expect(all[1].rect.x > all[0].rect.x)
        let first = "SATELLITE-0".count
        #expect(all.prefix(first).allSatisfy { $0.fill == 0 } && all[first..<(2 * first)].allSatisfy { $0.fill == 1 && $0.satellite == 0 })
        #expect(all[2 * first].satellite == 1 && all[2 * first].fill == 0)
    }

    // A set packed from the one before is packed as if afresh: in the same order,
    // and resampled, dropped and reordered, its sensor cone switched off. Where
    // every name is the same, the labels are the ones set before.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func packsFromThePreviousSetAsAfresh() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let epoch = try #require(ISO8601DateFormatter().date(from: "2026-10-01T06:00:00Z")).timeIntervalSince1970 * 1000
        let propagators = try OrbitMotionTests.records.map { try SGP4Propagator($0.meanElements) }
        func satellite(_ index: Int, id: String, at time: Double) throws -> PointSatellite {
            PointSatellite(
                id: id, name: id, trajectory: try #require(SampledTrajectory(propagators[index], around: time)), color: SIMD4(1, 0, 0, 1),
                footprint: Footprint(swath: .default, coneHalfAngleDegrees: 10))
        }
        let first = try [satellite(0, id: "A", at: epoch), satellite(1, id: "B", at: epoch), satellite(1, id: "C", at: epoch + 600_000)]
        let before = PreparedSatellites(first, device: device, labelScale: 2)

        func expectPackedAlike(_ satellites: [PointSatellite]) throws {
            let reused = PreparedSatellites(satellites, device: device, labelScale: 2, reusing: before)
            let fresh = PreparedSatellites(satellites, device: device, labelScale: 2)
            func bytes(_ buffer: MTLBuffer?) throws -> [UInt8] {
                let buffer = try #require(buffer)
                return Array(UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
            }
            #expect(try bytes(reused.samples) == bytes(fresh.samples))
            #expect(try bytes(reused.instances) == bytes(fresh.instances))
            #expect(reused.motions == fresh.motions)
            #expect(reused.windows.map(\.firstIndex) == fresh.windows.map(\.firstIndex))
            #expect(reused.windows.map(\.isComplete) == fresh.windows.map(\.isComplete))
            #expect(reused.indexByID == fresh.indexByID)
            #expect(reused.labels?.sizes == fresh.labels?.sizes)
        }
        try expectPackedAlike(first)
        #expect(PreparedSatellites(first, device: device, labelScale: 2, reusing: before).labels?.glyphs === before.labels?.glyphs)
        var changed = [first[2], first[0]]
        changed[0].footprint = nil
        try expectPackedAlike(changed + [satellite(1, id: "B", at: epoch + 3_600_000)])
    }

    // A space draws nothing and has no cell; the atlas must still count it as held.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func keepsTheAtlasForNamesWithSpaces() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let first = try #require(LabelText(names: ["ISS (ZARYA)"], scale: 1.75, device: device))
        let again = try #require(LabelText(names: ["ISS (ZARYA)", "ISS"], scale: 1.75, device: device))
        #expect(first.texture === again.texture)
    }

    // From the satellite, the camera is south of it and above its horizon, and
    // looks back at it.
    @Test func tracksFromWhereTheWebAppDoes() {
        let target = SIMD3<Double>(7_000_000, 0, 0)
        let pose = TrackingCamera().pose(target: target)
        #expect(abs(simd.distance(pose.position, target) - 5_531_727) < 1)
        #expect(pose.position.x > target.x && pose.position.z < 0)
        #expect(simd.distance(normalize(target - pose.position), -pose.back) < 1e-12)
        #expect(abs(dot(cross(pose.right, pose.up), pose.back) - 1) < 1e-12)
    }

    @Test func opensWhereTheWebAppDoes() {
        let camera = OrbitCamera.home(aspectRatio: 390.0 / 844.0)
        #expect(abs(camera.latitude * 180 / .pi - 25) < 1e-9)
        #expect((15_000_000...40_000_000).contains(camera.altitude))
    }

    // The overlay is drawn with clip coordinates worked out per cube face, and
    // sampled by the globe with Metal's own cube lookup: the two have to agree on
    // which way each face faces, or every ground track lands somewhere else.
    @MainActor
    @Test(
        .enabled(if: MTLCreateSystemDefaultDevice() != nil),
        arguments: [
            SIMD3<Double>(1, 0.2, 0.1), SIMD3(-1, 0.3, -0.2), SIMD3(0.2, 1, 0.3), SIMD3(-0.1, -1, 0.2), SIMD3(0.3, -0.2, 1), SIMD3(0.1, 0.3, -1),
            SIMD3(0.8, 0.7, 0.1),
        ])
    func drawsTheGroundOverlayWhereTheGlobeSamplesIt(direction: SIMD3<Double>) async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let libraries = try await ShaderLibrary.make(device: device)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = libraries.precise.makeFunction(name: "overlayVertex")
        descriptor.fragmentFunction = libraries.fast.makeFunction(name: "overlayFragment")
        descriptor.colorAttachments[0].pixelFormat = .r8Unorm
        let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
        let cube = try #require(GroundOverlay.makeCube(size: GroundOverlay.size, device: device))

        // A corridor across `direction`, 200 km wide.
        let centre = normalize(direction)
        let along = normalize(cross(centre, SIMD3(0, 0, 1) + SIMD3(0.3, 0, 0)))
        let vertices = GroundOverlay.corridor(from: centre - 0.01 * along, to: centre + 0.01 * along, starboardKm: 100, portKm: 100)
        let buffer = try #require(vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        let commands = try #require(queue.makeCommandBuffer())
        GroundOverlay.draw(commands, into: cube, pipeline: pipeline, vertices: buffer, count: vertices.count)

        // Sampled at the corridor and on the far side of the Earth.
        let sampler = try await device.makeLibrary(
            source: """
                #include <metal_stdlib>
                using namespace metal;
                kernel void probe(texturecube<float> overlay [[texture(0)]], device float *out [[buffer(0)]], constant float3 *directions [[buffer(1)]],
                                  uint i [[thread_position_in_grid]]) {
                    constexpr sampler nearest(filter::nearest);
                    out[i] = overlay.sample(nearest, directions[i]).r;
                }
                """, options: nil
        ).makeFunction(name: "probe")
        let probe = try await device.makeComputePipelineState(function: try #require(sampler))
        let output = try #require(device.makeBuffer(length: 2 * MemoryLayout<Float>.stride, options: .storageModeShared))
        var directions = [SIMD3<Float>(centre), SIMD3<Float>(-centre)]
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(probe)
        encoder.setTexture(cube, index: 0)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBytes(&directions, length: MemoryLayout<SIMD3<Float>>.stride * 2, index: 1)
        encoder.dispatchThreads(MTLSize(width: 2, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 2, height: 1, depth: 1))
        encoder.endEncoding()
        await withCheckedContinuation { finished in
            commands.addCompletedHandler { _ in finished.resume() }
            commands.commit()
        }
        let values = output.contents().bindMemory(to: Float.self, capacity: 2)
        #expect(values[0] > 0.2, "nothing drawn where \(direction) samples")
        #expect(values[1] == 0, "drawn on the far side of \(direction)")
    }

    // The cube is made when ground tracks are shown and dropped when they are
    // hidden. A new one holds whatever was in its memory, so the globe samples
    // none before corridors are drawn into it, the second time as the first.
    @MainActor
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func makesTheGroundOverlayOnlyWhileShown() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let queue = try #require(device.makeCommandQueue())
        let libraries = try await ShaderLibrary.make(device: device)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = libraries.precise.makeFunction(name: "overlayVertex")
        descriptor.fragmentFunction = libraries.fast.makeFunction(name: "overlayFragment")
        descriptor.colorAttachments[0].pixelFormat = .r8Unorm
        let pipeline = try await device.makeRenderPipelineState(descriptor: descriptor)
        let epoch = try #require(ISO8601DateFormatter().date(from: "2026-10-01T06:00:00Z")).timeIntervalSince1970 * 1000
        let iss = OrbitMotionTests.records[1]
        let trajectory = try #require(SampledTrajectory(try SGP4Propagator(iss.meanElements), around: epoch))
        let satellite = PointSatellite(
            id: "ISS", name: "ISS", trajectory: trajectory, color: SIMD4(1, 1, 1, 1),
            footprint: Footprint(swath: SwathExtents(starboardKm: 100, portKm: 100), coneHalfAngleDegrees: 10))
        let overlay = try #require(GroundOverlay(device: device))
        func frame(shown: Bool) throws {
            let commands = try #require(queue.makeCommandBuffer())
            overlay.encode(commands, pipeline: pipeline, satellites: [satellite], at: epoch, enabled: shown, device: device)
            commands.commit()
        }
        func show() async throws {
            try frame(shown: true)
            #expect(overlay.texture.width == GroundOverlay.size)
            #expect(!overlay.hasCoverage)
            // Worked out off the main thread, and drawn by the frame after.
            let deadline = Date().addingTimeInterval(10)
            while !overlay.hasCoverage, Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
                try frame(shown: true)
            }
            #expect(overlay.hasCoverage)
        }

        #expect(overlay.texture.width == 1)
        try await show()
        try frame(shown: false)
        #expect(overlay.texture.width == 1)
        #expect(!overlay.hasCoverage)
        try await show()
    }
    // A satellite is its point and its name: a tap on the name, far from the
    // point, picks it, and a tap on a point beats a neighbour's name over it.
    @Test func picksASatelliteByItsLabel() throws {
        let point = CGPoint(x: 100, y: 100)
        let label = CGRect(x: 110, y: 92, width: 120, height: 16)
        #expect(Picking.score(of: CGPoint(x: 200, y: 101), point: point, label: label) != nil)
        #expect(Picking.score(of: CGPoint(x: 200, y: 101), point: point, label: nil) == nil)
        #expect(Picking.score(of: CGPoint(x: 200, y: 130), point: point, label: label) == nil)
        let onPoint = try #require(Picking.score(of: CGPoint(x: 150, y: 101), point: CGPoint(x: 150, y: 100), label: nil))
        let onLabel = try #require(Picking.score(of: CGPoint(x: 150, y: 101), point: point, label: label))
        #expect(onPoint < onLabel)
    }

    // The flight home ends where it is going, the shorter way round.
    @Test func fliesHomeTheShorterWay() {
        let from = OrbitCamera(latitude: 0.2, longitude: 3.0, altitude: 2_000_000, heading: 6.0)
        let home = OrbitCamera.home(aspectRatio: 0.5)
        let start = OrbitCamera.between(from, home, t: 0)
        let end = OrbitCamera.between(from, home, t: 1)
        #expect(abs(start.longitude - from.longitude) < 1e-9 && abs(start.altitude - from.altitude) < 1e-3)
        #expect(abs(end.latitude - home.latitude) < 1e-9 && abs(end.longitude - home.longitude) < 1e-9)
        #expect(abs(end.altitude - home.altitude) < 1e-3)
        #expect(abs(remainder(end.heading - home.heading, 2 * .pi)) < 1e-9)
        // From 6 rad to 0 is a quarter turn on, not most of one back.
        #expect(OrbitCamera.between(from, home, t: 0.5).heading > from.heading)
    }
    // A flight into tracking sets off from the pose the camera was in and lands
    // on the one it is heading for, upright all the way.
    @Test func fliesFromOnePoseToAnother() {
        let from = OrbitCamera.home(aspectRatio: 0.5).pose()
        let to = TrackingCamera().pose(target: SIMD3(0, 7_000_000, 0))
        let start = PoseFlight.pose(from: from, to: to, t: 0)
        let end = PoseFlight.pose(from: from, to: to, t: 1)
        #expect(simd.distance(start.position, from.position) < 1e-3 && simd.distance(start.back, from.back) < 1e-9)
        #expect(simd.distance(end.position, to.position) < 1e-3 && simd.distance(end.back, to.back) < 1e-9)
        for t in stride(from: 0.0, through: 1.0, by: 0.1) {
            let pose = PoseFlight.pose(from: from, to: to, t: t)
            #expect(abs(simd.length(pose.right) - 1) < 1e-9 && abs(dot(pose.right, pose.up)) < 1e-9)
            #expect(simd.length(pose.position) > ellipsoidRadii.x)
        }
    }
}
