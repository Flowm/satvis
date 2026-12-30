import SatvisCore
import SatvisRender
import SwiftUI

/// What is drawn of each satellite, and what the globe is: the iPhone's Components, Globe
/// and Map panels in one, less the choices a TV has no use for.
struct ViewPanel: View {
    @Bindable var session: Session

    var body: some View {
        TVPanel(title: String(localized: "View")) {
            TVRow(title: String(localized: "Home view"), image: .lucideEarth) { session.goHome() }
            TVHeading(String(localized: "Satellites show"))
            ForEach(SatelliteComponents.named, id: \.0) { name, component in
                let isOn = session.catalog.components.contains(component)
                TVRow(title: name, isOn: isOn) { session.catalog.setComponent(component, enabled: !isOn) }
            }
            TVHeading(String(localized: "Projection"))
            ForEach(GlobeProjection.allCases, id: \.self) { projection in
                TVRow(title: projection == .threeD ? String(localized: "Globe") : String(localized: "Flat map"), isOn: session.observer == nil && session.projection == projection)
                {
                    session.choose(projection)
                }
            }
            TVHeading(String(localized: "Camera"))
            ForEach(CameraFrame.allCases, id: \.self) { frame in
                TVRow(title: frame == .fixed ? String(localized: "Fixed to the Earth") : String(localized: "Fixed to the stars"), isOn: session.cameraFrame == frame) {
                    session.cameraFrame = frame
                }
            }
            TVHeading(String(localized: "Map"))
            ForEach(BaseLayer.allCases, id: \.self) { layer in
                TVRow(title: layer.title, isOn: session.baseLayer == layer) { session.baseLayer = layer }
            }
            TVRow(title: String(localized: "Terrain"), isOn: session.terrain) { session.terrain.toggle() }
        }
    }
}
