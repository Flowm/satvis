import SatvisCore
import SatvisRender
import SwiftUI

/// A numeric table under its caption, scrolling sideways where the panel is
/// narrower than its columns: the web app's BenchmarkTable.
struct BenchmarkTable<Item>: View {
    enum Tone {
        case good, warn, bad
    }

    struct Column {
        var label: String
        var numeric: Bool
        /// A cell's colour.
        var tone: (Item) -> Tone?
        var value: (Item) -> String

        init(_ label: String, numeric: Bool = true, tone: @escaping (Item) -> Tone? = { _ in nil }, value: @escaping (Item) -> String) {
            self.label = label
            self.numeric = numeric
            self.tone = tone
            self.value = value
        }
    }

    let caption: String
    let items: [Item]
    let columns: [Column]
    /// Noise, kept to show it: struck through rather than dropped.
    var struck: (Item) -> Bool = { _ in false }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 2) {
                    GridRow {
                        ForEach(columns.indices, id: \.self) { index in
                            Text(columns[index].label)
                                .gridColumnAlignment(columns[index].numeric ? .trailing : .leading)
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    ForEach(items.indices, id: \.self) { row in
                        let item = items[row]
                        let isStruck = struck(item)
                        GridRow {
                            ForEach(columns.indices, id: \.self) { index in
                                Text(columns[index].value(item))
                                    .foregroundStyle(Self.colour(columns[index].tone(item), struck: isStruck))
                                    .strikethrough(isStruck)
                            }
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
                .fixedSize()
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private static func colour(_ tone: Tone?, struck: Bool) -> Color {
        if struck {
            return .secondary
        }
        return switch tone {
        case .good: .panelGreen
        case .warn: .panelAmber
        case .bad: .red
        case nil: .primary
        }
    }
}

extension View {
    /// Sets `message` back to nil `delay` after each time it is set, as the tabs'
    /// "Copied" captions.
    func clears(_ message: Binding<String?>, after delay: Duration) -> some View {
        task(id: message.wrappedValue) {
            if message.wrappedValue != nil {
                try? await Task.sleep(for: delay)
                message.wrappedValue = nil
            }
        }
    }
}
