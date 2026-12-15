import Foundation
import OSLog
import SatvisData
import SatvisRender

nonisolated private let log = Logger(subsystem: "org.frcy.app.satvis", category: "imagery")

struct GlobeResources {
    let site: URL
    private let tiles = TileFetcher.shared
    private let keptTiles = KeptTiles.applicationSupport()

    /// Fetches a 3D model by its path under /data/models/, for the globe and the info
    /// panel's close-up: the models the site serves for its own globe, cached as the tiles are.
    var modelLoader: @Sendable (String) async -> Data? {
        { [tiles, site = self.site] file in
            let url = site.appending(path: "data/models").appending(path: file)
            do {
                return try await tiles.tile(url, contentType: "model/gltf-binary")
            } catch {
                log.error("\(url, privacy: .public): \(error, privacy: .public)")
                return nil
            }
        }
    }

    var tileLoader: @Sendable (TileRequest) async -> Data? {
        { [tiles, keptTiles] request in
            if request.keeps, let data = keptTiles.read(request.url) {
                return data
            }
            do {
                let data = try await tiles.tile(request.url, contentType: request.contentType, headers: request.headers, bytes: request.bytes, isDated: request.isDated)
                if request.keeps {
                    keptTiles.keep(data, for: request.url)
                }
                return data
            } catch is CancellationError {
                return nil
            } catch let error as URLError where error.code == .cancelled {
                return nil
            } catch {
                log.error("\(request.url, privacy: .public): \(error, privacy: .public)")
                return nil
            }
        }
    }
}
