import SatvisCore
import SatvisRender
import SwiftUI

extension Color {
    /// The colour a satellite of this class is drawn in on the globe.
    init(orbitClass: OrbitClass) {
        let rgb = orbitClass.color
        self.init(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}
