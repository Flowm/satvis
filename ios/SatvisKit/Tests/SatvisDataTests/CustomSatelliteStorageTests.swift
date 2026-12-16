import Foundation
import SatvisCore
import Testing

@testable import SatvisData

@Suite struct CustomSatelliteStorageTests {
    @Test func keepsTheSatellitesForTheNextLaunch() {
        let storage = CustomSatelliteStorage(file: URL.temporaryDirectory.appending(path: "custom-\(UUID())/customSatellites.json"))
        #expect(storage.satellites().isEmpty)
        let satellites = CustomSatellites.parse(
            """
            MY ISS
            1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992
            2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658
            """
        ).satellites
        storage.keep(satellites)
        #expect(storage.satellites() == satellites)
        storage.keep([])
        #expect(storage.satellites().isEmpty)
    }
}
