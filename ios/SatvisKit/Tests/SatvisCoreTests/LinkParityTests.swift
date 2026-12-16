import Foundation
import Testing

@testable import SatvisCore

/// The URL codec against the web app's own (urlCodec.ts, through
/// scripts/parity/generate.mjs): each kind of parameter, then whole links.
@Suite(.formatsInEnglishUS) struct LinkParityTests {
    private static func links() throws -> [String: Any] {
        let root = try #require(try JSONSerialization.jsonObject(with: Parity.fixture("parity")) as? [String: Any])
        return try #require(root["links"] as? [String: Any])
    }

    private static func stations(_ json: Any?) -> [LinkStation]? {
        (json as? [[String: Any]])?.map {
            LinkStation(latitude: ($0["lat"] as! NSNumber).doubleValue, longitude: ($0["lon"] as! NSNumber).doubleValue, name: $0["name"] as? String)
        }
    }

    @Test func honoursTheVocabulariesTheFixturesWereWrittenFor() throws {
        let vocabularies = try #require(Self.links()["vocabulary"] as? [String: Any])
        #expect(vocabularies["pixelRatioRange"] as? [Double] == [PixelRatioLadder.range.lowerBound, PixelRatioLadder.range.upperBound])
        let vocabulary = vocabularies.compactMapValues { $0 as? [String] }
        #expect(vocabulary["components"] == LinkCodec.components)
        #expect(vocabulary["layers"] == LinkCodec.layers)
        #expect(vocabulary["baseLayers"] == LinkCodec.baseLayers)
        #expect(vocabulary["frameRates"] == FrameRate.allCases.map(\.rawValue))
        #expect(vocabulary["terrain"] == LinkCodec.terrains)
        #expect(vocabulary["stars"] == StarMapName.allCases.map(\.rawValue))
        #expect(vocabulary["overpass"] == OverpassMode.allCases.map(\.rawValue))
        #expect(vocabulary["scenes"] == LinkCodec.scenes)
        #expect(vocabulary["unseen"] == UnseenMode.allCases.map(\.rawValue))
        #expect(vocabulary["cameras"] == CameraFrame.allCases.map(\.rawValue))
        #expect(vocabulary["fpsPanels"] == SceneState.FPSPanel.allCases.map(\.rawValue))
        #expect(vocabulary["benchmarkModes"] == SceneState.BenchmarkMode.allCases.map(\.rawValue))
    }

    @Test func climbsThePixelRatioLadderAsTheWebAppDoes() throws {
        let ladders = try #require(Self.links()["pixelRatioLadders"] as? [[String: Any]])
        #expect(!ladders.isEmpty)
        for ladder in ladders {
            let screen = try #require((ladder["screen"] as? NSNumber)?.doubleValue)
            #expect(PixelRatioLadder.rungs(screen: screen) == ladder["rungs"] as? [String], "\(screen)")
            let values = try #require(ladder["values"] as? [String: NSNumber])
            let offered = try #require(ladder["offered"] as? [String: Any])
            for ratio in values.keys {
                #expect(PixelRatioLadder.value(ratio, screen: screen) == values[ratio]?.doubleValue, "\(ratio) at \(screen)")
                #expect(PixelRatioLadder.offered(ratio, screen: screen) == offered[ratio] as? String, "\(ratio) at \(screen)")
            }
        }
    }

    @Test func readsAndWritesEachKindAsTheWebAppDoes() throws {
        let kinds = try #require(Self.links()["fieldKinds"] as? [[String: Any]])
        for entry in kinds {
            let kind = try #require(entry["kind"] as? String)
            let parses = try #require(entry["parses"] as? [[String: Any]])
            let formats = try #require(entry["formats"] as? [[String: Any]])
            for test in parses {
                let raw = try #require(test["raw"] as? String)
                let want = test["value"]
                let label = "\(kind) parses \"\(raw)\""
                switch kind {
                case "plainString": #expect(FieldKind<String>.plain.parse(raw) == want as? String, "\(label)")
                case "replayLabel": #expect(FieldKind<String>.replayLabel.parse(raw) == want as? String, "\(label)")
                case "pixelRatio": #expect(FieldKind<String>.ratioOrNative(PixelRatioLadder.range).parse(raw) == want as? String, "\(label)")
                case "overpass": #expect(FieldKind<OverpassMode>.enumeration.parse(raw)?.rawValue == want as? String, "\(label)")
                case "fpsPanel": #expect(FieldKind<SceneState.FPSPanel>.enumeration.parse(raw)?.rawValue == want as? String, "\(label)")
                case "benchmarkMode": #expect(FieldKind<SceneState.BenchmarkMode>.enumeration.parse(raw)?.rawValue == want as? String, "\(label)")
                case "frameRate": #expect(FieldKind<FrameRate>.enumeration.parse(raw)?.rawValue == want as? String, "\(label)")
                case "stringList": #expect(FieldKind<[String]>.list.parse(raw) == want as? [String], "\(label)")
                case "tildeEscapedStringList": #expect(FieldKind<[String]>.tildeEscapedList.parse(raw) == want as? [String], "\(label)")
                case "components": #expect(FieldKind<[String]>.closedList(LinkCodec.components).parse(raw) == want as? [String], "\(label)")
                case "layers": #expect(FieldKind<[String]>.layerList(LinkCodec.layers).parse(raw) == want as? [String], "\(label)")
                case "groundStationList": #expect(FieldKind<[LinkStation]>.stations.parse(raw) == Self.stations(want), "\(label)")
                case "timestamp":
                    let parsed: String?? = FieldKind<String?>.timestamp.parse(raw)
                    if let want = want as? String {
                        #expect(parsed == .some(want), "\(label)")
                    } else {
                        #expect(parsed == nil, "\(label)")
                    }
                default: Issue.record("no kind \(kind)")
                }
            }
            for test in formats {
                let input = test["input"]
                let want = test["value"] as? String
                let label =
                    "\(kind) formats \((try? JSONSerialization.data(withJSONObject: input ?? NSNull(), options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "?")"
                switch kind {
                case "plainString": #expect(FieldKind<String>.plain.format(input as! String) == want, "\(label)")
                case "replayLabel": #expect(FieldKind<String>.replayLabel.format(input as! String) == want, "\(label)")
                case "pixelRatio": #expect(FieldKind<String>.ratioOrNative(PixelRatioLadder.range).format(input as! String) == want, "\(label)")
                case "overpass": #expect(OverpassMode(rawValue: input as! String).flatMap(FieldKind<OverpassMode>.enumeration.format) == want, "\(label)")
                case "fpsPanel": #expect(SceneState.FPSPanel(rawValue: input as! String).flatMap(FieldKind<SceneState.FPSPanel>.enumeration.format) == want, "\(label)")
                case "benchmarkMode":
                    #expect(SceneState.BenchmarkMode(rawValue: input as! String).flatMap(FieldKind<SceneState.BenchmarkMode>.enumeration.format) == want, "\(label)")
                case "frameRate": #expect(FrameRate(rawValue: input as! String).flatMap(FieldKind<FrameRate>.enumeration.format) == want, "\(label)")
                case "stringList": #expect(FieldKind<[String]>.list.format(input as! [String]) == want, "\(label)")
                case "tildeEscapedStringList": #expect(FieldKind<[String]>.tildeEscapedList.format(input as! [String]) == want, "\(label)")
                case "components": #expect(FieldKind<[String]>.closedList(LinkCodec.components).format(input as! [String]) == want, "\(label)")
                case "layers": #expect(FieldKind<[String]>.layerList(LinkCodec.layers).format(input as! [String]) == want, "\(label)")
                case "groundStationList": #expect(FieldKind<[LinkStation]>.stations.format(Self.stations(input)!) == want, "\(label)")
                case "timestamp": #expect(FieldKind<String?>.timestamp.format(input as? String) == want, "\(label)")
                default: Issue.record("no kind \(kind)")
                }
            }
        }
    }

    @Test func readsWholeLinksOntoAPresetAndWritesThemBack() throws {
        let links = try Self.links()
        let presets = try #require(links["presets"] as? [String: [String: String]])
        let cases = try #require(links["cases"] as? [[String: Any]])
        #expect(cases.count > 10)
        for test in cases {
            let preset = try #require(presets[test["preset"] as! String])
            let query = test["query"] as! String
            let label = "\(test["preset"]!) ?\(query)"
            let defaults = LinkCodec.defaults(preset: preset)
            let read = LinkCodec.read(LinkQuery(parsing: query), defaults: defaults)
            let want = try #require(test["state"] as? [String: Any])
            #expect(read.state.elements == want["elements"] as? [String], "\(label)")
            #expect(read.state.sats == want["sats"] as? [String], "\(label)")
            #expect(read.state.xsats == want["xsats"] as? [String], "\(label)")
            #expect(read.state.tags == want["tags"] as? [String], "\(label)")
            #expect(read.state.gs == Self.stations(want["gs"]), "\(label)")
            #expect(read.state.track == want["track"] as? String, "\(label)")
            #expect(read.state.replay == want["replay"] as? String, "\(label)")
            #expect(read.state.replayLayer == want["replaylayer"] as? String, "\(label)")
            #expect(read.state.overpass.rawValue == want["overpass"] as? String, "\(label)")
            #expect(read.state.layers == want["layers"] as? [String], "\(label)")
            #expect(read.state.terrain == want["terrain"] as? String, "\(label)")
            #expect(read.state.stars.rawValue == want["stars"] as? String, "\(label)")
            #expect(read.state.scene == want["scene"] as? String, "\(label)")
            #expect(read.state.unseen.rawValue == want["unseen"] as? String, "\(label)")
            #expect(read.state.camera.rawValue == want["camera"] as? String, "\(label)")
            #expect(read.state.pixelRatio == want["pixelratio"] as? String, "\(label)")
            #expect(read.state.frameRate.rawValue == want["framerate"] as? String, "\(label)")
            #expect(read.state.time == want["time"] as? String, "\(label)")
            #expect(read.invalid == test["invalid"] as? [String], "\(label)")
            let written = LinkCodec.write(read.state, foreign: read.foreign, defaults: defaults).string
            #expect(written == test["written"] as? String, "\(label)")
        }
    }
}

extension LinkParityTests {
    // The store's own rule over a link's layers, and the Map panel's choice of a base
    // map, which the app keeps whole though it draws only its own base maps.
    @Test func keepsTheLayersAsTheWebAppsStoreDoes() throws {
        let stacks = try #require(Self.links()["layerStacks"] as? [[String: Any]])
        #expect(!stacks.isEmpty)
        for stack in stacks {
            let named = try #require(stack["named"] as? [String])
            let layers = MapLayers(named)
            #expect(layers.tokens == stack["layers"] as? [String], "\(named)")
            let withBase = try #require(stack["withBase"] as? [String: [String]])
            for (base, want) in withBase {
                let base = try #require(BaseLayer(rawValue: base))
                #expect(layers.withBase(base).tokens == want, "\(named) with \(base)")
            }
        }
    }

    @Test func showsAnalyticsWhatTheWebAppShowsIt() throws {
        let cases = try #require(Self.links()["sanitized"] as? [[String: String]])
        #expect(!cases.isEmpty)
        for test in cases {
            #expect(sanitizedForAnalytics(test["url"]!) == test["sanitized"], "\(test["url"]!)")
        }
    }
}

@Suite struct LinkTests {
    // As the web app's router reads a path: the last segment, less `.html`.
    @Test func namesThePresetByThePath() {
        #expect(Link("https://satvis.space/").preset == nil)
        #expect(Link("https://satvis.space/ot?tags=OT").preset == "ot")
        #expect(Link("https://satvis.space/ot.html").preset == "ot")
        #expect(Link("/ot?tags=OT#x").query["tags"] == "OT")
        #expect(Link("/?tags=&sats=ISS+(ZARYA)").query["sats"] == "ISS (ZARYA)")
        #expect(Link("?time=2026-10-04T08:52Z").query["time"] == "2026-10-04T08:52Z")
        #expect(Link("/default?tags=OT").preset == nil)
    }

    @Test func writesALinkOnTheSite() throws {
        let site = try #require(URL(string: "https://satvis.space"))
        #expect(Link().url(site: site).absoluteString == "https://satvis.space/")
        let ot = Link(preset: "ot", query: LinkQuery(parsing: "sats=NOAA+19&gs=48.1351,11.5820"))
        #expect(ot.url(site: site).absoluteString == "https://satvis.space/ot?sats=NOAA+19&gs=48.1351,11.5820")
        let local = try #require(URL(string: "http://localhost:8080/"))
        #expect(Link(query: LinkQuery(parsing: "tags=")).url(site: local).absoluteString == "http://localhost:8080/?tags=")
    }

    @Test func namesAFrameRateOnlyOffTheDefault() {
        var query = LinkQuery(parsing: "tags=OT&framerate=30")
        query.setFrameRate(.max)
        #expect(query.string == "tags=OT&framerate=max")
        query.setFrameRate(.sixty)
        #expect(query.string == "tags=OT")
    }
}
