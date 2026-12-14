import SwiftUI

/// A panel beside the menu column: its title and a close button over a rule level
/// with the column's, and under it what it holds, scrolling only where it would
/// run past `maxHeight`.
struct ToolPanelView<Content: View>: View {
    /// Which panel: its title, its width, and whether what it holds scrolls itself, as
    /// a list does, and is only told the height left under the title (`panelRoom`).
    let panel: ToolPanel
    /// How tall it may run, title and all: down to the clock deck. Nil leaves it
    /// what it is offered.
    let maxHeight: CGFloat?
    let onClose: () -> Void
    @ViewBuilder let content: Content
    /// Dynamic Type's scale, as the menu column's rows take it, so that the title
    /// row is as tall as the column's first and the two rules meet.
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    /// What it holds, measured, which the scroll view is as tall as where it fits.
    @State private var contentHeight: CGFloat?
    /// The title row and its rule, measured.
    @State private var headerHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(panel.title)
                    .font(.panelTitle.weight(.semibold))
                Spacer(minLength: 8)
                Button("Close", systemImage: "xmark", action: onClose)
                    .titleRowButton(side: PanelMetrics.row * scale)
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            Divider()
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .named(Self.space)).maxY
                } action: {
                    headerHeight = $0
                }
            if panel.scrollsItself {
                // Told, not capped: a frame's maxHeight grows to the cap.
                content
                    .environment(\.panelRoom, maxHeight.map { max($0 - headerHeight, 0) })
            } else {
                // Not a ViewThatFits between the content and a scroll view: capped
                // from outside, it squeezed a note to one line and stretched the
                // title row.
                ScrollView {
                    padded(content)
                }
                .measuresContent(height: $contentHeight)
                .frame(height: contentHeight.map { min($0, (maxHeight ?? .infinity) - headerHeight) })
            }
        }
        .coordinateSpace(.named(Self.space))
        .frame(maxWidth: panel.cardWidth)
        .panel()
        // Rows of small text, which the globe's labels showed through.
        .environment(\.panelDensity, .dense)
    }

    private static var space: String { "toolPanel" }

    private func padded(_ content: Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            content
        }
        .font(.panelLabel)
        .toggleStyle(MarkToggleStyle())
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A group of a panel under a small title, as the web app's panels head theirs.
struct PanelSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.panelCaption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
    }
}

/// One of a few, side by side: the web app's radio buttons, where the names are short.
struct Segments<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let options: [(String, Value)]

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.1) { name, value in
                Text(name).tag(value)
            }
        }
        .panelSegmented()
    }
}

/// Rows on an inset card, as Settings groups them, a hairline between each two
/// from the names' edge: a panel's switches, choices and places.
struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .body) private var markWidth = PanelRowMetrics.markWidth

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows.indices, id: \.self) { index in
                    rows[index]
                        .overlay(alignment: .top) {
                            if index > 0 {
                                Divider()
                                    .padding(.leading, PanelRowMetrics.inset + markWidth + PanelRowMetrics.spacing)
                            }
                        }
                }
            }
        }
        .background(Color.panelRaised)
        .clipShape(.rect(cornerRadius: 12))
    }
}

/// Where a card's row puts its mark and name, in points at the default text size,
/// which the card's hairlines start level with.
enum PanelRowMetrics {
    static let markWidth: CGFloat = 24
    static let inset: CGFloat = 14
    static let spacing: CGFloat = 12
}

/// A card's row: a mark in a column of its own, so the names line up, and the name,
/// cut short rather than wrapped, as the web app's rows are.
struct PanelRow<Mark: View, Title: View>: View {
    @ViewBuilder let mark: Mark
    @ViewBuilder let title: Title
    @ScaledMetric(relativeTo: .body) private var markWidth = PanelRowMetrics.markWidth
    @ScaledMetric(relativeTo: .body) private var height = PanelMetrics.row

    var body: some View {
        HStack(spacing: PanelRowMetrics.spacing) {
            mark
                .frame(width: markWidth)
            title
                .lineLimit(1)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, PanelRowMetrics.inset)
        .frame(minHeight: height)
        .contentShape(.rect)
    }
}

/// A row pressed lit, and greyed while it is disabled, as the web app's rows.
struct PanelRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.12 : 0))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A switch's mark: iOS's selection circle, empty or filled with a tick, and on a
/// Mac its own checkbox's square, as the web app's.
private struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        #if os(macOS)
            RoundedRectangle(cornerRadius: 4)
                .fill(isOn ? Color.panelAccent : .clear)
                .strokeBorder(isOn ? Color.panelAccent : .white.opacity(0.35), lineWidth: 1.5)
                .overlay {
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.panelSurface)
                    }
                }
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
        #else
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.body)
                .symbolRenderingMode(.palette)
                .foregroundStyle(isOn ? Color.panelSurface : .white.opacity(0.35), Color.panelAccent)
                .accessibilityHidden(true)
        #endif
    }
}

/// A choice's mark, the web app's radio button: a ring, filled with a dot once chosen.
private struct RadioMark: View {
    let isOn: Bool
    @ScaledMetric(relativeTo: .body) private var side = PanelMetrics.row < 44 ? 16.0 : 20.0

    var body: some View {
        ZStack {
            Circle()
                .fill(isOn ? Color.panelAccent : .clear)
                .strokeBorder(isOn ? Color.panelAccent : .white.opacity(0.35), lineWidth: 1.5)
            if isOn {
                Circle()
                    .fill(Color.panelSurface)
                    .frame(width: side * 0.375, height: side * 0.375)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// A switch as a card's row, led by its mark, its name dimmed while off, as the web
/// app's; still a switch to VoiceOver and to the UI tests.
private struct MarkToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            PanelRow {
                CheckMark(isOn: configuration.isOn)
            } title: {
                configuration.label
                    .foregroundStyle(configuration.isOn ? .primary : .secondary)
            }
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityRepresentation {
            // Not pinned to `.switch`: that nests a second, unhittable switch in
            // the row for VoiceOver and the UI tests to stop at.
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
        }
    }
}

/// One of several, a row each with the chosen one's radio button filled and its name
/// lit: the web app's radio buttons, where the names are long.
struct Choices<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(String, Value)]

    var body: some View {
        PanelCard {
            ForEach(options, id: \.1) { name, value in
                Button {
                    selection = value
                } label: {
                    PanelRow {
                        RadioMark(isOn: selection == value)
                    } title: {
                        Text(name)
                            .foregroundStyle(selection == value ? .primary : .secondary)
                    }
                }
                .buttonStyle(PanelRowStyle())
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
    }
}

/// A card's row that acts rather than chooses, the web app's `toolbarPlace`: an icon
/// in the circle's place, or a spinner while it waits, and a name, lit where the sky
/// view stands.
struct Place: View {
    let title: Text
    let image: ImageResource
    let isHere: Bool
    let isMuted: Bool
    /// What VoiceOver hears of the spinner, shown while there is one.
    let waitingFor: LocalizedStringKey?
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconSize = 20.0

    init(_ title: Text, image: ImageResource, isHere: Bool = false, isMuted: Bool = false, waitingFor: LocalizedStringKey? = nil, action: @escaping () -> Void) {
        self.title = title
        self.image = image
        self.isHere = isHere
        self.isMuted = isMuted
        self.waitingFor = waitingFor
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            PanelRow {
                if let waitingFor {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text(waitingFor))
                } else {
                    Image(image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                }
            } title: {
                title
            }
            .foregroundStyle(isHere ? Color.panelAccent : isMuted ? .secondary : .primary)
            .background(.white.opacity(isHere ? 0.08 : 0))
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(isHere ? .isSelected : [])
    }
}

/// A line under a panel's settings, as the web app's `toolbarNote`.
struct Note: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.panelNote)
            .foregroundStyle(.secondary)
    }
}
