import SatvisCore
import SwiftUI

/// The bar along the bottom: what can be opened, and the clock.
struct MenuBar: View {
    let session: Session
    let chrome: TVChrome
    let focus: FocusState<TVChrome.FocusTarget?>.Binding

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TVMenuItem.bar) { item in
                Button {
                    if item == .explore {
                        chrome.explore()
                    } else {
                        chrome.toggle(item)
                    }
                } label: {
                    VStack(spacing: 8) {
                        Image(item.image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 36, height: 36)
                        Text(item.title)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .frame(width: 138, height: 92)
                }
                .buttonStyle(TVButtonStyle(isOn: chrome.panel == item))
                .focused(focus, equals: .bar(item))
                .accessibilityLabel(item.title)
            }
            Spacer(minLength: 24)
            ClockControls(clock: session.clock)
                .disabled(session.benchmark.isRunning)
        }
        .padding(12)
        .panel(cornerRadius: 28)
        .environment(\.panelDensity, .dense)
    }
}

extension TVMenuItem {
    /// Its icon, the iPhone menu's where that has the entry.
    var image: ImageResource {
        switch self {
        case .explore: .lucideEarth
        case .scenes: .lucideBookmark
        case .satellites: .lucideSatellite
        case .locations: .lucideMapPin
        case .view: .lucideLayers
        case .about: .lucideInfo
        case .benchmark: .lucideGauge
        }
    }
}

/// The clock and how fast it runs.
private struct ClockControls: View {
    let clock: ViewerClock

    var body: some View {
        // Once a second, as a paused clock falls behind the present, and Now comes up.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let state = clock.clock
            HStack(spacing: 8) {
                button("Slower", "backward.fill") { clock.step(rungs: -1) }
                button(state.isPlaying ? "Pause" : "Play", state.isPlaying ? "pause.fill" : "play.fill") { clock.togglePlaying() }
                button("Faster", "forward.fill") { clock.step(rungs: 1) }
                button("Back to now", "arrow.counterclockwise") { clock.goLive() }
                    .disabled(!clock.isAway)
                ClockStamp(clock: clock)
                    .frame(width: 300)
            }
        }
    }

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .frame(width: 84, height: 92)
        }
        .buttonStyle(TVButtonStyle())
        .accessibilityLabel(title)
    }
}

/// The time drawn, its day, and how fast it passes where that is not in real time.
struct ClockStamp: View {
    let clock: ViewerClock

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let date = Date(timeIntervalSince1970: clock.now() / 1000)
            let state = clock.clock
            VStack(spacing: 2) {
                Text(UTCClock.time(date))
                    .font(.system(size: 44, weight: .semibold).monospacedDigit())
                Group {
                    if !state.isPlaying {
                        Text("Paused · \(Formats.weekdayDate(date)) UTC")
                    } else if state.multiplier != 1 {
                        Text("\(SimulationClock.rateLabel(state.multiplier)) · \(Formats.weekdayDate(date))")
                    } else {
                        Text(verbatim: "\(Formats.weekdayDate(date)) UTC")
                    }
                }
                .font(.system(size: 23).monospacedDigit())
                .foregroundStyle(clock.isAway ? Color.panelAmber : Color.panelInk.opacity(0.6))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Clock")
    }
}

extension Session {
    /// Play/Pause, but not during a benchmark, which measures at the clock it set.
    func playPause() {
        if !benchmark.isRunning {
            clock.togglePlaying()
        }
    }

    /// Steps the clock, but not during a benchmark either.
    func skip(by milliseconds: Double) {
        if !benchmark.isRunning {
            clock.scrub(to: clock.now() + milliseconds)
        }
    }
}

extension ViewerClock {
    /// Whether it is away from where it rests, in its time or its speed.
    var isAway: Bool { clock.multiplier != 1 || clock.isOffPresent(at: Self.real()) || clock.isPinned }
}

/// Over the globe alone: the clock, and for a few seconds what the remote's buttons do.
struct ExploreHints: View {
    let session: Session
    let chrome: TVChrome
    @State private var showsHints = true

    var body: some View {
        HStack(alignment: .bottom) {
            if showsHints || session.isPicking {
                HStack(spacing: 36) {
                    ForEach(hints, id: \.text) { hint in
                        Label {
                            Text(hint.text)
                        } icon: {
                            Image(systemName: hint.symbol)
                                .foregroundStyle(Color.panelAccent)
                        }
                    }
                }
                .font(.caption)
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
                .panel(cornerRadius: 24)
                .transition(.opacity)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("Hints")
            }
            Spacer()
            ClockStamp(clock: session.clock)
                .shadow(color: .black, radius: 6)
                .fixedSize()
                // Clear of the sky view's elevation tape.
                .padding(.trailing, session.observer == nil ? 0 : 90)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .task(id: chrome.hints) {
            withAnimation { showsHints = true }
            guard (try? await Task.sleep(for: .seconds(8))) != nil else {
                return
            }
            withAnimation { showsHints = false }
        }
    }

    private var hints: [(symbol: String, text: String)] {
        let select = session.isPicking ? String(localized: "Click to place the location") : String(localized: "Click to select")
        let ring: [(String, String)] =
            switch chrome.ring {
            case .zoom:
                [
                    ("plus.magnifyingglass", String(localized: "Up and down to zoom")),
                    ("arrow.left.and.right", String(localized: "10 minutes")),
                ]
            case .turn: [("dpad", String(localized: "Ring to turn"))]
            }
        return [("hand.draw", String(localized: "Swipe to turn"))] + ring + [
            ("dot.circle", select),
            ("arrow.triangle.2.circlepath", chrome.ring == .zoom ? String(localized: "Hold for ring to turn") : String(localized: "Hold for ring to zoom")),
        ]
    }
}
