import SatvisCore
import SwiftUI

/// The passes to come, of a satellite over every station or of every satellite shown over
/// one; Select replays one, as a tap on the iPhone's.
struct PassList: View {
    let subject: PassSubject
    let session: Session
    let chrome: TVChrome
    @State private var now = ViewerClock.real()

    /// As many as anyone steps through with a remote.
    private static let most = 50

    var body: some View {
        let (all, settled, progress) = subject.passes(in: session.passes, at: now)
        let passes = all.visible(at: now, past: false).prefix(Self.most)
        Group {
            if !session.passes.hasStations {
                TVNote(String(localized: "Add a location to see when it passes over."))
            } else if !settled {
                TVNote(
                    progress.map { String(localized: "Computing passes… \($0.done.formatted()) of \($0.total.formatted()) satellites") } ?? String(localized: "Computing passes…"))
            } else if passes.isEmpty {
                TVNote(String(localized: "No upcoming passes."))
            }
            ForEach(passes, id: \.self) { pass in
                Button {
                    replay(pass)
                } label: {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(isStation ? pass.satelliteName : pass.station).font(.caption).lineLimit(1)
                            Text(verbatim: "\(pass.startLabel) – \(pass.endLabel)").font(.caption2.monospacedDigit()).opacity(0.6)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(pass.countdown(at: now)).font(.caption.monospacedDigit())
                            Text(verbatim: pass.columns.primary).font(.caption2.monospacedDigit()).opacity(0.6)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                .buttonStyle(TVButtonStyle(radius: 14))
                .accessibilityHint("Replays the pass")
            }
        }
        .task(id: session.clock.clock) {
            while !Task.isCancelled {
                now = session.clock.now()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func replay(_ pass: Pass) {
        // Its card may have stayed open as Clear all hid it.
        if let entry = session.catalog.catalog.entries[pass.satellite] {
            session.catalog.activate(entry)
        }
        // A replay seen from the sky turns the clock alone, so it is seen from the pass's station.
        if let observer = session.observer, observer != pass.stationID {
            session.enterSky(at: pass.stationID)
        }
        session.replay.replay(pass, recorded: nil, among: [])
        session.select(nil)
        chrome.explore()
    }

    private var isStation: Bool {
        if case .station = subject { true } else { false }
    }
}
