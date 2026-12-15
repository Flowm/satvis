import SwiftUI

/// A word for the user that goes by itself, on a panel.
struct NoticeBanner: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.panelLabel)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .panel()
            .padding(.horizontal, 16)
            .transition(.opacity)
    }
}
