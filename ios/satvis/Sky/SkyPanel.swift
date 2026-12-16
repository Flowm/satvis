import SatvisCore
import SatvisRender
import SwiftUI

/// Looking up from a place: the web app's Sky panel. Each place's row enters the
/// sky view standing there, or moves a view already up; its settings stay in
/// sight on the globe, disabled where they need the sky view (ADR 0003).
struct SkyPanel: View {
    @Bindable var session: Session
    @State private var locating = false

    var body: some View {
        let inSky = session.observer != nil
        let here = session.observer.flatMap(session.passes.station)
        // The Geolocation station is My location's, so it has no row of its own.
        let places = session.passes.stations.filter { $0.name != StationList.geolocation }
        PanelSection("Look up from") {
            PanelCard {
                Place(Text("My location"), image: .lucideLocateFixed, isHere: here?.name == StationList.geolocation, waitingFor: locating ? "Finding your location" : nil) {
                    Task {
                        locating = true
                        defer { locating = false }
                        await session.lookUpFromHere()
                    }
                }
                .disabled(locating)
                ForEach(places) { station in
                    Place(Text(verbatim: station.displayName), image: .lucideMapPin, isHere: here?.id == station.id) {
                        session.enterSky(at: station.id)
                    }
                    // A fix in flight would move the view after this tap.
                    .disabled(locating)
                }
                if inSky {
                    Place(Text("Back to the globe"), image: .lucideGlobe, isMuted: true) {
                        session.leaveSky()
                    }
                    .disabled(locating)
                }
            }
            if places.isEmpty {
                Note("Locations you add are listed here too.")
            }
        }
        if Platform.aimsByDevice {
            PanelSection("Aiming") {
                // Waiting on the sensor, a second tap must not start a second probe.
                PanelCard {
                    Toggle(
                        isOn: Binding {
                            session.aim.compass.isAiming && !session.aim.compass.isProbing
                        } set: { _ in
                            session.aim.toggleCompass()
                        }
                    ) {
                        Waiting("Use compass", while: session.aim.compass.isProbing, as: "Waiting for the motion sensor")
                    }
                    .disabled(!inSky || session.aim.compass.isProbing)
                }
            }
            PanelSection("Camera") {
                PanelCard {
                    Toggle(
                        isOn: Binding {
                            session.aim.passthrough.isShowing
                        } set: { _ in
                            session.aim.togglePassthrough()
                        }
                    ) {
                        Waiting("Show camera", while: session.aim.isStartingCamera, as: "Starting the camera")
                    }
                    .disabled(!inSky || session.aim.isStartingCamera)
                }
                Note("The sky through the camera, aimed by compass.")
            }
        }
        #if os(macOS)
            // The keys only the Mac's globe takes (`GlobeView`), as the web app's
            // note shows only where there is a keyboard.
            PanelSection("Aiming") {
                Note("WASD walks the observer, Q and E change height.")
            }
        #endif
        PanelSection("Out of sight") {
            Segments(title: "Out of sight", selection: $session.unseen, options: UnseenMode.allCases.map { ($0.rawValue.capitalized, $0) })
                .disabled(!inSky)
            Note("In Earth's shadow, too far away or during daylight.")
        }
    }
}

/// A switch's name, with a spinner beside it while it waits, as the web app's
/// replaces the mark.
private struct Waiting: View {
    let title: LocalizedStringKey
    let waiting: Bool
    /// What VoiceOver hears of the spinner.
    let what: LocalizedStringKey

    init(_ title: LocalizedStringKey, while waiting: Bool, as what: LocalizedStringKey) {
        self.title = title
        self.waiting = waiting
        self.what = what
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            if waiting {
                ProgressView()
                    .accessibilityLabel(Text(what))
            }
        }
    }
}
