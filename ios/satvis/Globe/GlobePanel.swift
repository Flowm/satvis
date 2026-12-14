import SatvisCore
import SatvisRender
import SwiftUI

/// The globe's projection and camera: the web app's Globe panel, less the
/// Columbus projection the app does not draw (ADR 0009). It writes the same view
/// as the Sky panel, so in the sky view no projection is chosen, and choosing one
/// leaves it for that projection; the Sky panel enters it, as it names a place
/// (ADR 0003). The camera mode stays to be chosen in 2D, as on the web, where
/// only the globe turns with it.
struct GlobePanel: View {
    @Bindable var session: Session

    var body: some View {
        let inSky = session.observer != nil
        PanelSection("Projection") {
            Picker(
                "Projection",
                selection: Binding<GlobeProjection?> {
                    inSky ? nil : session.projection
                } set: { projection in
                    if let projection {
                        session.choose(projection)
                    }
                }
            ) {
                ForEach(GlobeProjection.allCases, id: \.self) { projection in
                    Text(verbatim: projection.rawValue).tag(GlobeProjection?.some(projection))
                }
            }
            .panelSegmented()
            if inSky {
                Note("Select a projection to leave sky view.")
            }
        }
        PanelSection("Camera") {
            Segments(title: "Camera", selection: $session.cameraFrame, options: CameraFrame.allCases.map { ($0.rawValue, $0) })
                .disabled(inSky)
            if inSky {
                Note("The sky view holds the camera.")
            }
        }
    }
}
