import SatvisCore
import SatvisRender
import SwiftUI

/// How the globe is drawn and what that costs, and hiding the UI: the web app's
/// Graphics panel, less the scene effects and MSAA, which the app does not switch,
/// and Render only on change, which it always does but while the FPS overlay or the
/// benchmark measures (`FramePacer.mustDraw`).
struct GraphicsPanel: View {
    @Bindable var session: Session
    let hideUI: () -> Void
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // Hide UI first, so a phone shows it without scrolling, and the frame rate
        // in view under it, as the web app's panel.
        PanelCard {
            Place(Text("Hide UI"), image: .lucideEyeOff, action: hideUI)
                .tooltip("For a clear view of the globe. Show UI, top right, brings it back.")
            Toggle("FPS", isOn: $session.showsPerformance)
            Toggle(
                "Benchmark",
                isOn: Binding {
                    session.showsBenchmark
                } set: {
                    session.setShowsBenchmark($0)
                })
        }
        PanelSection("Frame rate") {
            Segments(
                title: "Frame rate",
                selection: $session.frameRate,
                options: Session.frameRates.map { ($0 == Session.maximumFrameRate ? "Max" : "\($0) fps", $0) })
        }
        // Each rung named by the ratio it draws at here; a link keeps `native`, so
        // it opens at each screen's own. A ratio off the ladder, from a link or a
        // scene saved on another ladder, gets a segment of its own: a Picker whose
        // selection matches no tag is undefined.
        let offered = PixelRatioLadder.offered(session.pixelRatio, screen: displayScale)
        let ratios = PixelRatioLadder.rungs(screen: displayScale) + (offered == nil ? [session.pixelRatio] : [])
        PanelSection("Pixel ratio") {
            Segments(
                title: "Pixel ratio",
                selection: Binding {
                    offered ?? session.pixelRatio
                } set: {
                    session.pixelRatio = $0
                },
                options:
                    ratios
                    .sorted { PixelRatioLadder.value($0, screen: displayScale) < PixelRatioLadder.value($1, screen: displayScale) }
                    .map { ratio in
                        ("\(PixelRatioLadder.value(ratio, screen: displayScale).formatted(.number.precision(.fractionLength(0...2))))x", ratio)
                    })
        }
    }
}
