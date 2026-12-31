import Metal
import SatvisCore
import SatvisRender
import SwiftUI

/// The globe, with the sky view's instruments at its scale, or the reticle Select picks
/// under. A smaller stage than the screen, scaled up to it: what the
/// renderer sizes in points for a phone in the hand, its labels at 13 among them, reads
/// from a sofa at 23, and a pick reaches as far around the reticle.
struct GlobeStage: View {
    let session: Session
    @Bindable var chrome: TVChrome
    /// What the reticle is on, by the renderer's id.
    @State private var target: String?
    /// The stage's size, for a pick at its middle.
    @State private var size = CGSize.zero

    /// Screen points to one of the stage's.
    static let scale = 1.75
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let stage = CGSize(width: proxy.size.width / Self.scale, height: proxy.size.height / Self.scale)
            ZStack {
                RemoteGlobeView(
                    hasRemote: chrome.place == .globe, remote: remote, pixelsPerPoint: pixelsPerPoint(stage), screenScale: Self.scale * displayScale,
                    frameRate: min(session.frameRate.framesPerSecond, 60), onRenderer: session.attach)
                if session.observer != nil, let renderer = session.renderer {
                    SkyHUD(
                        renderer: renderer, onOpen: { _ in },
                        // No controls along the top: the tapes run from edge to edge, inside
                        // what a TV may cut off.
                        controls: TopControls(
                            menu: CGRect(x: 30, y: 26, width: 0, height: 0), buttons: CGRect(x: stage.width - 50, y: 26, width: 0, height: 0)),
                        deckTop: stage.height - (chrome.place == .menu ? 130 : 70), notice: nil
                    )
                    // Its card is a button, which would take the focus from the globe.
                    .disabled(true)
                }
            }
            .frame(width: stage.width, height: stage.height)
            .scaleEffect(Self.scale, anchor: .topLeading)
            .onChange(of: stage, initial: true) { _, stage in size = stage }
            // Off the stage, which would scale its name up from a third of the pixels.
            if session.observer == nil, chrome.place == .globe {
                Reticle(name: target.flatMap(name), isPicking: session.isPicking)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .ignoresSafeArea()
        .task(id: chrome.place == .globe && session.observer == nil) {
            guard chrome.place == .globe, session.observer == nil else {
                target = nil
                return
            }
            // Five times a second: the pick goes over every satellite.
            while !Task.isCancelled {
                let under = session.isPicking ? nil : session.renderer?.entity(at: middle, viewSize: size)
                if under != target {
                    target = under
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// Drawable pixels to a point of the stage, by the resolution chosen.
    private func pixelsPerPoint(_ stage: CGSize) -> Double {
        guard stage.height > 0 else {
            return Self.scale
        }
        let lines = Self.lines(displayScale)
        return TVResolution.pixelsPerPoint(session.pixelRatio, stage: stage.height, lines: lines, automatic: .automatic(lines: lines, device: Self.device))
    }

    /// The GPU the globe is drawn on, for what it draws in time.
    static let device = MTLCreateSystemDefaultDevice()
    /// Points down the stage: every TV is 1,080 of its own.
    static let height = 1080 / scale

    /// The screen's height in pixels.
    static func lines(_ displayScale: Double) -> Int { Int(1080 * displayScale) }

    private var middle: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    private var remote: GlobeRemote {
        GlobeRemote(
            ring: chrome.ring, click: pick, hold: chrome.switchRing,
            skip: { session.skip(by: Double($0) * TVChrome.skip) },
            playPause: session.playPause, back: chrome.showMenu)
    }

    /// Select on the globe: what the reticle or the sky view's crosshair is on opens its
    /// card, a spot being picked becomes a station, and a click on nothing brings the menu.
    private func pick() {
        // A card would close the benchmark's panel, and end its run.
        if session.benchmark.isRunning {
            chrome.showMenu()
            return
        }
        // Off the globe, as on the way back from the sky: the pick goes on.
        if session.isPicking, session.renderer?.groundPoint(at: middle, viewSize: size) == nil {
            return
        }
        if session.observer != nil {
            if let lock = session.renderer?.skyLock(viewSize: size) {
                chrome.showCard(of: .satellite(lock.id))
            } else {
                chrome.showMenu()
            }
            return
        }
        let wasPicking = session.isPicking
        session.tap(at: middle, viewSize: size)
        if let selection = session.selection, !session.isPicking {
            chrome.showCard(of: selection)
        } else if !wasPicking {
            chrome.showMenu()
        }
    }

    /// What a renderer's id is called.
    private func name(_ id: String) -> String? {
        switch Selection(rendererID: id) {
        case .satellite(let id): session.catalog.catalog.entries[id]?.name
        case .station(let id): session.passes.station(id)?.displayName
        }
    }
}

/// The mark in the middle that Select picks under, with the name of what it is on.
private struct Reticle: View {
    let name: String?
    let isPicking: Bool

    var body: some View {
        let color = name != nil || isPicking ? Color.panelGreen : Color.panelInk.opacity(0.55)
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var path = Path(ellipseIn: CGRect(x: c.x - 19, y: c.y - 19, width: 38, height: 38))
            for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] {
                path.move(to: CGPoint(x: c.x + 26 * dx, y: c.y + 26 * dy))
                path.addLine(to: CGPoint(x: c.x + 42 * dx, y: c.y + 42 * dy))
            }
            // Over bright ground and the dark sky alike.
            context.stroke(path, with: .color(.black.opacity(0.5)), lineWidth: 7)
            context.stroke(path, with: .color(color), lineWidth: 2.6)
        }
        .frame(width: 92, height: 92)
        .overlay(alignment: .top) {
            if let name {
                Text(name)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.panelInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(Color.panelSurface.opacity(0.85), in: .capsule)
                    .fixedSize()
                    .offset(y: 102)
            }
        }
        .accessibilityElement()
        .accessibilityIdentifier("Reticle")
        .accessibilityLabel(name ?? "Nothing under the reticle")
        .allowsHitTesting(false)
    }
}
