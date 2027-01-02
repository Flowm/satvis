import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import SatvisRender

@Suite struct MosaicTests {
    /// A little-endian TIFF as GDAL writes the mosaic: the full image, normally 1024 px,
    /// and its 512 px overview, both in 512 px WebP blocks, with the full image's tile
    /// index past the header's first read and its last tile left out.
    private static func file(tiepointX: Double = -20_037_508.342_789_244, big: Bool = false, width: UInt64 = 1024) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 20_100)
        func put(_ value: UInt64, at offset: Int, size: Int) {
            for index in 0..<size {
                bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (8 * index))
            }
        }
        bytes[0] = 0x49
        bytes[1] = 0x49
        let offsetSize = big ? 8 : 4
        let countSize = big ? 8 : 2
        let entrySize = big ? 20 : 12
        let first = big ? 16 : 8
        put(big ? 43 : 42, at: 2, size: 2)
        if big { put(8, at: 4, size: 2) }
        put(UInt64(first), at: offsetSize, size: offsetSize)
        var data = 1_000
        // A directory at `at` of (tag, type, values) entries, chained to `next`.
        func directory(at: Int, next: Int, _ entries: [(tag: UInt64, type: UInt64, values: [UInt64])], outOfLine: [UInt64: Int] = [:]) {
            put(UInt64(entries.count), at: at, size: countSize)
            for (index, entry) in entries.enumerated() {
                let field = at + countSize + index * entrySize
                let size = entry.type == 3 ? 2 : entry.type == 4 ? 4 : 8
                put(entry.tag, at: field, size: 2)
                put(entry.type, at: field + 2, size: 2)
                put(UInt64(entry.values.count), at: field + 4, size: offsetSize)
                var target = field + 4 + offsetSize
                if size * entry.values.count > offsetSize {
                    target = outOfLine[entry.tag] ?? data
                    if outOfLine[entry.tag] == nil {
                        data += size * entry.values.count
                    }
                    put(UInt64(target), at: field + 4 + offsetSize, size: offsetSize)
                }
                for (offset, value) in entry.values.enumerated() {
                    put(value, at: target + offset * size, size: size)
                }
            }
            put(UInt64(next), at: at + countSize + entries.count * entrySize, size: offsetSize)
        }
        let half = 20_037_508.342_789_244
        directory(
            at: first, next: 256,
            [
                (256, big ? 16 : 4, [width]), (257, big ? 16 : 4, [width]), (259, 3, [50001]), (322, 3, [512]), (323, 3, [512]),
                (324, big ? 16 : 4, [30_000, 31_000, 32_000, 0]), (325, big ? 16 : 4, [100, 200, 300, 0]),
                (33550, 12, [(2 * half / Double(width)).bitPattern, (2 * half / Double(width)).bitPattern, 0]),
                (33922, 12, [0, 0, 0, tiepointX.bitPattern, half.bitPattern, 0]),
            ], outOfLine: [324: 20_000, 325: 20_000 + 4 * offsetSize])
        directory(at: 256, next: 0, [(256, 3, [512]), (257, 3, [512]), (259, 3, [50001]), (322, 3, [512]), (323, 3, [512]), (324, 4, [40_000]), (325, 4, [400])])
        return bytes
    }

    private actor Reads {
        var ranges: [ClosedRange<Int>] = []
        func add(_ range: ClosedRange<Int>) { ranges.append(range) }
    }

    @Test func rejectsInvalidBigTIFFSpans() async {
        let limit = UInt64(Int.max)
        let first = 16 + 8
        let offsets = first + 5 * 20
        let next = first + 9 * 20
        let cases: [(Int, UInt64)] = [
            // Directory pointers, entry count and inline width.
            (8, .max), (8, limit), (16, .max), (16, limit), (next, .max), (first + 12, .max),
            // TileOffsets count, pointer and gap to TileByteCounts.
            (offsets + 4, .max), (offsets + 4, limit), (offsets + 12, .max), (offsets + 12, limit - 1), (offsets + 12, 10_000_000),
            // Individual tile offsets and byte counts.
            (20_000, .max), (20_000, limit - 1), (20_032, .max), (20_032, limit),
        ]
        for (at, value) in cases {
            var file = Self.file(big: true)
            withUnsafeBytes(of: value.littleEndian) { file.replaceSubrange(at..<(at + 8), with: $0) }
            let bytes = file
            await #expect(throws: MosaicError.self, "BigTIFF value \(value) at \(at)") {
                try await Mosaic.open(URL(string: "https://example.org/mosaic.tif")!) { range in
                    #expect(range == 0...16_383 || range == 20_000...20_063)
                    return Data(bytes[range.clamped(to: 0...(bytes.count - 1))])
                }
            }
        }
    }

    @Test func boundsSparseLevels() async throws {
        let url = URL(string: "https://example.org/mosaic.tif")!
        let bytes = Self.file(big: true, width: 512 << 8)
        let frame = try await Mosaic.open(url) { Data(bytes[$0]) }
        #expect(frame.levels[8]?.count == 4)
        #expect(frame.source.range?(TileKey(level: 8, x: 0, y: 0)) == 30_000...30_099)
        #expect(frame.source.range?(TileKey(level: 8, x: 255, y: 255)) == nil)

        let oversized = Self.file(width: 512 << 9)
        await #expect(throws: MosaicError.self) {
            try await Mosaic.open(url) { range in
                #expect(range.lowerBound == 0)
                return Data(oversized[range])
            }
        }
    }

    @Test func readsEachLevelsTilesFromTheHeaderAndIndex() async throws {
        let bytes = Self.file()
        let reads = Reads()
        let url = URL(string: "https://example.org/mosaic.tif")!
        let frame = try await Mosaic.open(url, credit: ["GOES-19 imagery: NOAA."]) { range in
            await reads.add(range)
            return Data(bytes[range.clamped(to: 0...(bytes.count - 1))])
        }
        // The header, then the full image's index past it.
        #expect(await reads.ranges == [0...16_383, 20_000...20_031])
        #expect(frame.credit == ["GOES-19 imagery: NOAA."])
        let source = frame.source
        #expect(source.maximumLevel == 1)
        #expect(source.projection == .webMercator && source.tileSize == 512)
        #expect(source.url(TileKey(level: 1, x: 1, y: 1)) == url)
        #expect(source.range?(TileKey(level: 0, x: 0, y: 0)) == 40_000...40_399)
        #expect(source.range?(TileKey(level: 1, x: 1, y: 0)) == 31_000...31_199)
        #expect(source.range?(TileKey(level: 1, x: 0, y: 1)) == 32_000...32_299)
        // Left out of the file, or finer than it goes.
        #expect(source.range?(TileKey(level: 1, x: 1, y: 1)) == nil)
        #expect(source.range?(TileKey(level: 2, x: 0, y: 0)) == nil)
    }

    /// A tile of one colour, as PNG, which ImageIO reads as it reads the file's WebP.
    private static func tile(red: UInt8) -> Data {
        var pixels = [UInt8](repeating: 255, count: 512 * 512 * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = red
            pixels[index + 1] = 0
            pixels[index + 2] = 0
        }
        let image = pixels.withUnsafeMutableBytes {
            CGContext(
                data: $0.baseAddress, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 512 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// The colour at `x`, `y` of `image`, from its top left.
    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes {
            let context = CGContext(
                data: $0.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        }
        return pixel
    }

    // GeoMosaicImagery.ts's geoMosaicPreview: the coarsest level that has a pixel for each
    // of the picture's, its tiles wrapped across the antimeridian.
    @Test func picturesTheFrameInPlateCarree() async throws {
        let bytes = Self.file()
        let frame = try await Mosaic.open(URL(string: "https://example.org/mosaic.tif")!) { Data(bytes[$0.clamped(to: 0...(bytes.count - 1))]) }
        let reads = Reads()
        let whole = try await frame.preview(.init(west: -170, south: -60, east: 170, north: 60), width: 64, height: 32) { range in
            await reads.add(range)
            return Self.tile(red: 200)
        }
        #expect(await reads.ranges == [40_000...40_399])
        #expect(whole.width == 64 && whole.height == 32)
        #expect(Self.pixel(whole, x: 32, y: 16) == [200, 0, 0, 255])

        // The full image's tiles, east of the antimeridian in its first column; its last
        // tile, left out of the file, is not asked for and stays transparent.
        let tiles: [ClosedRange<Int>: UInt8] = [30_000...30_099: 10, 31_000...31_199: 20, 32_000...32_299: 30]
        let wrapped = Reads()
        let across = try await frame.preview(.init(west: 170, south: -40, east: 190, north: 40), width: 400, height: 400) { range in
            await wrapped.add(range)
            return Self.tile(red: tiles[range] ?? 0)
        }
        #expect(Set(await wrapped.ranges) == Set(tiles.keys))
        // West of the antimeridian the second column, east of it the first, wrapped round.
        #expect(Self.pixel(across, x: 100, y: 100) == [20, 0, 0, 255])
        #expect(Self.pixel(across, x: 300, y: 100) == [10, 0, 0, 255])
        #expect(Self.pixel(across, x: 300, y: 300) == [30, 0, 0, 255])
        #expect(Self.pixel(across, x: 100, y: 300) == [0, 0, 0, 0])
    }

    @Test func refusesAFileThatIsNotTheWholeWorld() async {
        let bytes = Self.file(tiepointX: 0)
        await #expect(throws: MosaicError.self) {
            try await Mosaic.open(URL(string: "https://example.org/mosaic.tif")!) { Data(bytes[$0.clamped(to: 0...(bytes.count - 1))]) }
        }
        await #expect(throws: MosaicError.self) {
            try await Mosaic.open(URL(string: "https://example.org/page")!) { _ in Data("<!doctype html>".utf8) }
        }
    }

    @Test func listsTheSlotsTheItemLinksGive() throws {
        let url = URL(string: "https://example.org/geo/mosaic/collection.json")!
        let collection = Data(
            """
            {"links": [
              {"rel": "root", "href": "../catalog.json"},
              {"rel": "item", "href": "./2026/11/13/early.json", "datetime": "2026-11-13T02:00:00Z"},
              {"rel": "item", "href": "./2026/11/13/undated.json"},
              {"rel": "item", "href": "./2026/11/13/georing_mosaic_20261113T0300Z.json", "datetime": "2026-11-13T03:00:00Z"}
            ]}
            """.utf8)
        let slots = try #require(Mosaic.slots(collection: collection, at: url))
        let time = { (text: String) in try Date(text, strategy: .iso8601).timeIntervalSince1970 * 1000 }
        #expect(
            slots == [
                try time("2026-11-13T02:00:00Z"): URL(string: "https://example.org/geo/mosaic/2026/11/13/early.json")!,
                try time("2026-11-13T03:00:00Z"): URL(string: "https://example.org/geo/mosaic/2026/11/13/georing_mosaic_20261113T0300Z.json")!,
            ])
        #expect(Mosaic.slots(collection: Data("not json".utf8), at: url) == nil)
    }

    @Test func findsAnItemsFileAndAttribution() throws {
        let url = URL(string: "https://example.org/geo/mosaic/2026/11/13/georing_mosaic_20261113T0300Z.json")!
        let item = Data(
            """
            {"assets": {
              "thumbnail": {"href": "./thumb.png", "type": "image/png"},
              "image": {"href": "./georing_mosaic_20261113T0300Z.tif", "type": "image/tiff; application=geotiff; profile=cloud-optimized"}
            },
             "properties": {"georing:attribution": ["GOES-19 imagery: NOAA.", "Contains modified EUMETSAT Meteosat data 2026"]}}
            """.utf8)
        let file = try #require(Mosaic.file(item: item, at: url))
        #expect(file.url.absoluteString == "https://example.org/geo/mosaic/2026/11/13/georing_mosaic_20261113T0300Z.tif")
        #expect(file.credit == ["GOES-19 imagery: NOAA.", "Contains modified EUMETSAT Meteosat data 2026"])
        #expect(Mosaic.file(item: Data(#"{"assets": {}}"#.utf8), at: url) == nil)
    }
}
