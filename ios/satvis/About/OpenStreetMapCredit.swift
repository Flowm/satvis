import SwiftUI

/// OpenStreetMap's name in sight of the map, as the OpenStreetMap Foundation's
/// attribution guidelines ask, while the map draws its data: shown as that starts,
/// at launch or later, and faded after five seconds, as they allow. After that,
/// About's Acknowledgements has it, as they also allow. A tap opens them now.
struct OpenStreetMapCredit: View {
    /// Whether the terrain, which uses OpenStreetMap's data, is drawn.
    let isOwed: Bool
    /// Opens the Acknowledgements.
    let onOpen: () -> Void
    /// Until five seconds after it became owed.
    @State private var isShown = false

    var body: some View {
        Group {
            if isShown {
                Button(action: onOpen) {
                    // Tappable over the row's height, not just the small text's.
                    Text("© OpenStreetMap")
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .font(.panelCaption2)
                .foregroundStyle(.white.opacity(0.8))
                .shadow(color: .black, radius: 2)
                .padding(.leading, 8)
                .lineLimit(1)
                // Larger text, up to the room left of the play button.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .minimumScaleFactor(0.6)
                .transition(.opacity)
            }
        }
        .task(id: isOwed) {
            withAnimation { isShown = isOwed }
            guard isOwed else {
                return
            }
            // Cancelled when it stops being owed, which hides it anyway.
            guard (try? await Task.sleep(for: .seconds(5))) != nil else {
                return
            }
            withAnimation { isShown = false }
        }
    }
}
