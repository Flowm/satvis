import Foundation
import SatvisCore

/// What the globe menu is about.
enum GlobeMenuSubject: Hashable {
    /// A ground station's pin, by the station's id.
    case station(UUID)
    /// A place on the ground with no pin.
    case ground(GeoCoordinate)
}
