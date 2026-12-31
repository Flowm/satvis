import SwiftUI

/// A button on a panel: lit white with the focus on it, as the system's rows, and in the
/// web app's cyan where it is on.
struct TVButtonStyle: ButtonStyle {
    var isOn = false
    var radius: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isOn: isOn, radius: radius)
    }

    /// A view of its own, as only a view reads the focus.
    private struct Face: View {
        let configuration: Configuration
        let isOn: Bool
        let radius: CGFloat
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? Color.black : isOn ? Color.panelAccent : Color.panelInk)
                .background(isFocused ? Color.white : isOn ? Color.panelSelected : .clear, in: .rect(cornerRadius: radius))
                .opacity(isEnabled ? 1 : 0.35)
                .scaleEffect(configuration.isPressed ? 0.96 : isFocused ? 1.03 : 1)
                .animation(.snappy(duration: 0.15), value: isFocused)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }
    }
}

/// A panel over the globe's left: its title over rows that scroll with the focus.
struct TVPanel<Content: View>: View {
    let title: String
    var width: CGFloat = 700
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.headline)
                .padding(.horizontal, 36)
                .padding(.top, 28)
                .padding(.bottom, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    content
                }
                // Room for a focused row to grow in, which the scroll view would clip.
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .frame(width: width)
        .panel(cornerRadius: 28)
        .environment(\.panelDensity, .dense)
    }
}

/// A heading over a panel's rows.
struct TVHeading: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A note among a panel's rows.
struct TVNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
    }
}

/// A panel's row: a name, what it says at its trailing edge, and a tick where it is on.
struct TVRow: View {
    let title: String
    var detail: String?
    /// Whether it is ticked; nil for a row that is no choice.
    var isOn: Bool?
    var image: ImageResource?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                if let image {
                    Image(image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                }
                Text(title)
                    .font(.callout)
                    .lineLimit(1)
                Spacer(minLength: 12)
                if let detail {
                    Text(detail)
                        .font(.caption.monospacedDigit())
                        .opacity(0.6)
                }
                if let isOn {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 30))
                        .opacity(isOn ? 1 : 0.35)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 68)
        }
        .buttonStyle(TVButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue([detail, isOn.map { $0 ? "On" : "Off" }].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }
}

/// Tabs side by side, each called by its raw value.
struct TVTabs<Tab: Hashable & CaseIterable & RawRepresentable<String>>: View where Tab.AllCases: RandomAccessCollection {
    @Binding var selection: Tab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    Text(tab.rawValue).font(.caption).frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(TVButtonStyle(isOn: selection == tab))
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
    }
}

/// A fact in a card. It takes the focus, as a TV scrolls by nothing else.
struct TVFact: View {
    let label: String
    let value: String

    var body: some View {
        Face(label: label, value: value)
            .focusable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(value)")
    }

    private struct Face: View {
        let label: String
        let value: String
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(label)
                    .fixedSize()
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(value)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
            }
            .font(.caption)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(isFocused ? Color.panelSelected : .clear, in: .rect(cornerRadius: 14))
        }
    }
}
