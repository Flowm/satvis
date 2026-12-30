import CoreImage.CIFilterBuiltins
import SatvisCore
import SwiftUI

/// What Satvis is, where its data comes from, and its links, shown as codes to scan.
struct AboutPanel: View {
    let session: Session
    @State private var showsAcknowledgements = false
    @Environment(\.openURL) private var openURL

    private static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
    }()

    var body: some View {
        TVPanel(title: String(localized: "About Satvis")) {
            TVNote(
                String(
                    localized:
                        "Satvis is a free, open-source satellite tracker. It draws more than 16,000 satellites on a 3D globe in real time, predicts when each one passes over your locations, and shows the sky from where you stand."
                ))
            TVRow(title: "satvis.space", image: .lucideGlobe) { openURL(URL(string: "https://satvis.space/")!) }
            TVRow(title: String(localized: "Source code on GitHub"), image: .lucideGithub) { openURL(URL(string: "https://github.com/Flowm/satvis/")!) }
            TVRow(title: String(localized: "Privacy"), image: .lucideShield) { openURL(session.privacyPolicy) }
            TVRow(title: String(localized: "Share usage data"), isOn: session.analytics.isSharing, image: .lucideChartColumn) {
                session.analytics.setSharing(!session.analytics.isSharing)
            }
            .disabled(!session.analytics.isAvailable)
            TVRow(title: String(localized: "Acknowledgements"), image: .lucideScrollText) { showsAcknowledgements = true }
            TVNote(
                String(
                    localized:
                        "Element sets come from CelesTrak through satvis.space. What each satellite is comes from Jonathan McDowell's GCAT: data from J. McDowell, planet4589.org, under CC BY 4.0."
                ))
            TVNote(String(localized: "Version \(Self.version). Created by Florian Mauracher, under the MIT license."))
        }
        .fullScreenCover(isPresented: $showsAcknowledgements) {
            NavigationStack { AcknowledgementsView(map: session.mapCredits) }
                .background(Color.black.ignoresSafeArea())
                .showsLinksAsCodes()
        }
    }
}

extension View {
    /// Shows a link opened in it as a code to scan, as a TV has no browser. A full-screen
    /// cover needs its own: the code of the view under it waits until the cover has closed.
    func showsLinksAsCodes() -> some View {
        modifier(LinksAsCodes())
    }
}

private struct LinksAsCodes: ViewModifier {
    @State private var link: ShownLink?

    private struct ShownLink: Identifiable {
        let url: URL
        var id: URL { url }
    }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $link) { LinkCodeView(url: $0.url) }
            .environment(
                \.openURL,
                OpenURLAction { url in
                    link = ShownLink(url: url)
                    return .handled
                })
    }
}

/// A link as a code for a phone's camera.
private struct LinkCodeView: View {
    let url: URL

    var body: some View {
        VStack(spacing: 40) {
            if let code = Self.code(for: url) {
                Image(decorative: code, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 480, height: 480)
                    .padding(32)
                    .background(.white, in: .rect(cornerRadius: 28))
            }
            Text("Scan to open on your phone")
                .font(.headline)
            Text(verbatim: url.absoluteString)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.9).ignoresSafeArea())
        .focusable()
        .accessibilityElement(children: .combine)
    }

    private static func code(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
