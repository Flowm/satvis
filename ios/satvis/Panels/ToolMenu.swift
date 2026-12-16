import SwiftUI

/// The web app's menu column: one panel, the Menu toggle over a rule and the
/// entries under it, each its icon and its name, folding to the toggle alone so
/// that a phone's width is left to the globe. The entries scroll where they are
/// taller than `maxHeight` leaves them, as on a phone in landscape or at the larger
/// text sizes.
struct ToolMenu<Tools: View>: View {
    @Binding var isOpen: Bool
    /// How tall the column may be; nil where it may be as tall as it is.
    var maxHeight: CGFloat?
    @ViewBuilder let tools: Tools
    /// The toggle's row, measured.
    @State private var toggleHeight: CGFloat = 0
    /// The entries, measured.
    @State private var toolsHeight: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Named "Menu" either way, as the web app's toggle is; VoiceOver hears
            // what a tap does.
            Button {
                isOpen.toggle()
            } label: {
                Label("Menu", image: isOpen ? .lucideChevronUp : .lucideMenu)
                    // Swapped, not faded: a crossfade shows both at once.
                    .contentTransition(.identity)
                    .labelStyle(ToolLabelStyle(iconSide: 22))
            }
            .buttonStyle(ToolRowStyle())
            .accessibilityLabel(isOpen ? "Close menu" : "Menu")
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { toggleHeight = $0 }

            if isOpen {
                // In at once, where they will stand, for the growing panel to
                // uncover: faded in, they stood clear of it before it reached
                // them. Out faded, inside the shrinking panel.
                Group {
                    Divider()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            tools
                        }
                    }
                    .measuresContent(height: $toolsHeight)
                    .frame(height: shownToolsHeight)
                }
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        // As wide as its widest name, every row across all of it.
        .fixedSize()
        .labelStyle(ToolLabelStyle())
        .clipShape(.rect(cornerRadius: PanelMetrics.radius))
        .panel()
        .animation(.snappy(duration: 0.2), value: isOpen)
    }

    /// The entries' height, or the room under the toggle and its rule where that is less.
    private var shownToolsHeight: CGFloat? {
        guard let toolsHeight else {
            return nil
        }
        guard let maxHeight else {
            return toolsHeight
        }
        return min(toolsHeight, max(maxHeight - toggleHeight - 1, PanelMetrics.row))
    }
}

/// An entry of the menu column, highlighted while its panel is open. `hint` is
/// the web app's hover text, read by VoiceOver and shown as the pointer rests on it.
struct ToolEntry: View {
    let title: LocalizedStringKey
    let image: ImageResource
    let hint: LocalizedStringKey
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, image: image)
        }
        .buttonStyle(ToolRowStyle(isSelected: isSelected))
        // Named even where the column shows the icon alone.
        .accessibilityLabel(Text(title))
        .accessibilityHint(hint)
        .help(hint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An icon in a column of its own, so the names line up, and the name beside it.
/// The web app's sizes: an entry's icon 20 points, the Menu toggle's 22, each
/// centred in the folded column's square, and the name 40 points in, 8 past an
/// entry's icon.
private struct ToolLabelStyle: LabelStyle {
    /// The icon's side; the Lucide assets are 22 points.
    var iconSide: CGFloat = 20

    func makeBody(configuration: Configuration) -> some View {
        ToolLabel(configuration: configuration, iconSide: iconSide)
    }
}

private struct ToolLabel: View {
    let configuration: LabelStyleConfiguration
    let iconSide: CGFloat
    /// Scaled with the text, icon and all, as the system's controls are.
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @Environment(\.toolNamesFolded) private var folded

    var body: some View {
        // The name 4 points into the icon's square: 12 to the icon, 20 of it and 8.
        HStack(spacing: -4 * scale) {
            configuration.icon
                .scaleEffect(scale * iconSide / 22)
                .frame(width: PanelMetrics.row * scale)
            if !folded {
                configuration.title
                    .font(.panelLabel)
                    .lineLimit(1)
            }
        }
    }
}

/// A row of the column, across its width, a fingertip tall: folded to its toggle,
/// the column is the corner buttons' twin opposite.
private struct ToolRowStyle: ButtonStyle {
    var isSelected = false
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @Environment(\.toolNamesFolded) private var folded

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isSelected ? Color.panelAccent : .primary)
            // Folded, the icon's column alone: a row square, as the web app's. Open,
            // the web's 10 points and its border's 1 past the longest name.
            .padding(.trailing, folded ? 0 : 11)
            .frame(maxWidth: .infinity, minHeight: PanelMetrics.row * scale, alignment: .leading)
            .background(.white.opacity(configuration.isPressed || isSelected ? 0.12 : 0))
            // Changed at once, the press's and the open panel's alike: the panel's
            // animation faded the latter in after the former had gone, a flicker.
            .animation(nil, value: configuration.isPressed)
            .animation(nil, value: isSelected)
            .contentShape(.rect)
    }
}
