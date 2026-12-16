import Foundation
import SatvisCore

/// The custom satellites, on the device only as on the web (ADR 0014): a GP payload in
/// Application Support, so backups hold what cannot be fetched again.
public struct CustomSatelliteStorage: Sendable {
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    public static func applicationSupport() -> CustomSatelliteStorage {
        let base = (try? FileManager.default.appFolder(.applicationSupportDirectory)) ?? URL.temporaryDirectory
        return CustomSatelliteStorage(file: base.appending(path: "customSatellites.json"))
    }

    /// What was kept, or none for a file this build cannot read.
    public func satellites() -> [CustomSatellite] {
        (try? Data(contentsOf: file)).map(CustomSatellites.decode) ?? []
    }

    public func keep(_ satellites: [CustomSatellite]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? CustomSatellites.encode(satellites).write(to: file, options: .atomic)
    }
}
