import SatvisCore
import SwiftUI

/// The featured bookmarks as pictures to open, the TV's way in: each a satellite, a group
/// or a place already set up. The user's own bookmarks stay on their other devices, as an
/// Apple TV keeps no files an app can count on.
struct ScenesPanel: View {
    let session: Session
    let chrome: TVChrome
    let focus: FocusState<TVChrome.FocusTarget?>.Binding

    private static let cardWidth: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Scenes")
                .font(.headline)
                .padding(.horizontal, 36)
                .padding(.top, 28)
            if session.featured.isEmpty {
                TVNote(String(localized: "The scenes load once Satvis is online."))
                    .padding(28)
                    .focusable()
                    .focused(focus, equals: .panel)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 32) {
                    ForEach(session.featured) { bookmark in
                        SceneCard(bookmark: bookmark, summary: session.summary(bookmark.scene), picture: picture(bookmark), width: Self.cardWidth) {
                            open(bookmark)
                            session.select(nil)
                            chrome.explore()
                        }
                        // The panel's focus is its first card, not the one nearest the bar's entry.
                        .focused(focus, equals: bookmark.id == session.featured.first?.id ? .panel : .scene(bookmark.id))
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(cornerRadius: 28)
        .environment(\.panelDensity, .dense)
    }

    /// At the resolution chosen, which on a TV is the device's rather than the scene's.
    private func open(_ bookmark: Bookmark) {
        var scene = bookmark.scene
        if scene.query["pixelratio"] == nil, session.pixelRatio != "native" {
            scene.query["pixelratio"] = session.pixelRatio
        }
        session.open(scene)
    }

    private func picture(_ bookmark: Bookmark) -> Image? {
        bookmark.thumbnail.flatMap { session.featuredPictures[$0] }.flatMap(Image.init(encoded:))
    }
}

private struct SceneCard: View {
    let bookmark: Bookmark
    let summary: BookmarkSummary
    let picture: Image?
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Color.panelRaised
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let picture {
                            picture.resizable().scaledToFill()
                        } else {
                            Image(.lucideEarth).resizable().scaledToFit().frame(width: 72).opacity(0.3)
                        }
                    }
                    .clipped()
                VStack(alignment: .leading, spacing: 4) {
                    Text(bookmark.name).font(.callout.weight(.semibold))
                    Text(summary.what).font(.caption2).opacity(0.65)
                }
                .lineLimit(1)
                .padding(20)
            }
            .frame(width: width)
            .clipShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(TVButtonStyle(radius: 22))
        .accessibilityLabel(bookmark.name)
        .accessibilityHint(summary.what)
    }
}
