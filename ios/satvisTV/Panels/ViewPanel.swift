import SatvisCore
import SatvisRender
import SwiftUI

/// What is drawn of each satellite, and what the globe is: the iPhone's Components, Globe
/// and Map panels in one, less the choices a TV has no use for.
struct ViewPanel: View {
    @Bindable var session: Session
    @Environment(\.displayScale) private var displayScale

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
            resolutions
            TVHeading(String(localized: "Performance"))
            TVRow(title: String(localized: "FPS"), isOn: session.showsPerformance) { session.showsPerformance.toggle() }
            TVRow(title: String(localized: "FPS graph"), isOn: session.fpsPanel == .graph) {
                session.fpsPanel = session.fpsPanel == .graph ? .compact : .graph
            }
            TVRow(title: String(localized: "Benchmark"), image: .lucideGauge) { session.setShowsBenchmark(true) }
        }
    }

    /// The heights the globe can be drawn at, where the screen has more than one.
    @ViewBuilder private var resolutions: some View {
        let lines = GlobeStage.lines(displayScale)
        let offered = TVResolution.offered(lines: lines)
        if offered.count > 1 {
            TVHeading(String(localized: "Resolution"))
            TVRow(
                title: String(localized: "Automatic"), detail: Self.name(.automatic(lines: lines, device: GlobeStage.device)), isOn: session.pixelRatio == "native"
            ) { session.pixelRatio = "native" }
            ForEach(offered, id: \.self) { resolution in
                let ratio = "\(resolution.ratio(stage: GlobeStage.height))"
                TVRow(title: Self.name(resolution), isOn: session.pixelRatio == ratio) { session.pixelRatio = ratio }
            }
        }
    }

    private static func name(_ resolution: TVResolution) -> String {
        switch resolution {
        case .hd: "1080p"
        case .quadHD: "1440p"
        case .ultraHD: "4K"
        }
    }
}
