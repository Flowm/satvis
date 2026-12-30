import SwiftUI

// The app's surfaces, shared with the web app (src/css/main.css, `--panel-*`): the
// system's dark grouped backgrounds, a surface of `#1c1c1e` and on it raised rows of
// `#2c2c2e`, the system's separator between them, the web app's ink and cyan, and the
// system's red for what removes. Nothing blurs the globe: the open menu column cost an
// iPad mini's compositor 5.1 ms of GPU a frame in Liquid Glass, 1.2 ms frosted with
// `.ultraThinMaterial`, and 0.1 ms drawn. A shadow under it cost 0.8 ms more. Where
// a panel floats over the globe it has a light edge and a glow along the top where
// Liquid Glass has its rim, and lets the globe through as `PanelDensity` says.

extension Color {
    /// What floats over the globe, the info panel and the sheets: the web app's
    /// `#1c1c1e`.
    #if os(iOS)
        static let panelSurface = Color(uiColor: .secondarySystemGroupedBackground.atBaseLevel)
    #else
        static let panelSurface = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    #endif
    /// A row or a card on a surface: the web app's `#2c2c2e`, which a sheet's list
    /// rows already are.
    #if os(iOS)
        static let panelRaised = Color(uiColor: .tertiarySystemGroupedBackground.atBaseLevel)
    #else
        static let panelRaised = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    #endif
    /// The web app's `#edffff`. The secondary style is this, fainter: the web app's
    /// muted ink is it at 60 %.
    static let panelInk = Color(red: 0xED / 255, green: 1, blue: 1)
    /// The web app's cyan, `#7fd2ea`, for what is open or chosen.
    static let panelAccent = Color(red: 127 / 255, green: 210 / 255, blue: 234 / 255)
    /// The web app's filled button, `#3d7f93`: the cyan darkened to carry the ink,
    /// which on the cyan itself reads at 1.4 to 1.
    static let panelPrimary = Color(red: 0x3D / 255, green: 0x7F / 255, blue: 0x93 / 255)
    /// A segmented control's thumb: the system's dark gray 2, `#636366`.
    #if os(iOS)
        static let systemGray2 = Color(uiColor: .systemGray2)
    #else
        static let systemGray2 = Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)
    #endif
    /// A row lit on a card: the web app's `--panel-raised-hover`, `#3a3a3c`.
    static let panelRaisedHover = Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3C / 255)
    /// What is chosen, and a tab's count: the web app's `#ffffff1f`.
    static let panelSelected = Color.white.opacity(0x1F / 255)
    /// "Not where it rests", as on the web: the clock deck's reset, a stale element set.
    static let panelAmber = Color(red: 1, green: 0xD4 / 255, blue: 0x79 / 255)
    /// The web app's `#4ade80`: what could be seen, the sky view's lock and its chip.
    static let panelGreen = Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255)

    /// "#rrggbb", as the web app's tables write a colour; nil for any other.
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else {
            return nil
        }
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

#if os(iOS)
    extension UIColor {
        /// Resolved at the base level wherever it is drawn: a sheet's elevated level
        /// lifts the grouped backgrounds a step, `#2c2c2e` and `#3a3a3c`.
        fileprivate var atBaseLevel: UIColor {
            UIColor { traits in
                self.resolvedColor(with: traits.modifyingTraits { $0.userInterfaceLevel = .base })
            }
        }
    }
#endif

/// How much of the globe a surface over it hides: the web app's
/// `--panel-surface-float` and `--panel-surface-dense`.
enum PanelDensity {
    /// The menu column, the corner buttons, the clock deck and the sky view's card:
    /// a few large glyphs, which the globe can show through.
    case float
    /// The tool panels, the info panel and the sheets: rows of small text, which
    /// the globe and its labels show behind faintly, and do not bleed through.
    case dense

    var opacity: Double {
        switch self {
        case .float: 0.85
        case .dense: 0.9
        }
    }
}

extension EnvironmentValues {
    /// How dense the panels under it are.
    @Entry var panelDensity = PanelDensity.float
}

extension View {
    /// Floating over the globe, in the panels' ink, its corners `cornerRadius` points
    /// round: every panel's 16 unless told otherwise, the buttons' 12 and the 4 points
    /// the menu column sets its rows in, so the column folded to its toggle is a
    /// button's shape, not a capsule.
    func panel(cornerRadius: CGFloat = PanelMetrics.radius) -> some View {
        modifier(PanelBackground(cornerRadius: cornerRadius))
    }

    /// A button in a panel's title row: its icon alone, grey, on a fingertip's
    /// square, with no bezel, which a Mac's buttons otherwise have.
    func titleRowButton(side: CGFloat) -> some View {
        labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.body.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: side, height: side)
            .contentShape(.rect)
    }

    /// A navigation stack's list on what is behind it, the info panel's surface:
    /// the list's background and the stack's cleared, which were black on an iPad.
    func panelList() -> some View {
        #if os(macOS)
            scrollContentBackground(.hidden)
        #elseif os(tvOS)
            // A TV's lists have no background of their own.
            self
        #else
            scrollContentBackground(.hidden)
                .containerBackground(.clear, for: .navigation)
        #endif
    }

    /// A sheet on the dense surface, as the info panel: the system's is solid, or
    /// Liquid Glass, which blurs the globe behind it every frame.
    func panelSheet() -> some View {
        panelList()
            .presentationBackground(Color.panelSurface.opacity(PanelDensity.dense.opacity))
    }

    /// A segmented picker on a card's raised track. The system's track is a
    /// translucent fill, which let the globe's labels through a panel, and fainter
    /// still while disabled: UIKit dims the whole control.
    func panelSegmented() -> some View {
        pickerStyle(.segmented)
            .labelsHidden()
            .background(Color.panelRaised, in: PanelMetrics.segmentShape)
    }

    /// A scroll view that bounces only where it scrolls, and keeps `height` at what
    /// it holds, for a frame as tall as that where it fits.
    func measuresContent(height: Binding<CGFloat?>) -> some View {
        scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self, of: \.contentSize.height) { _, measured in
                height.wrappedValue = measured
            }
    }

    /// Hands `action` where the view is in the window, and again as that changes.
    func reportsFrame(_ action: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            action($0)
        }
    }
}

/// The surface of `panel(cornerRadius:)`, as dense as the environment says.
private struct PanelBackground: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.panelDensity) private var density

    private var shape: RoundedRectangle { .rect(cornerRadius: cornerRadius) }

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.panelInk)
            .background {
                shape.fill(Color.panelSurface.opacity(density.opacity))
                    .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.05), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35))))
            }
            .overlay(shape.strokeBorder(PanelEdge.gradient, lineWidth: 1))
    }
}

/// The panel's edge.
private enum PanelEdge {
    /// Brightest at the top leading corner and the bottom trailing one, as Liquid
    /// Glass's rim is.
    static let gradient = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.33), location: 0), .init(color: .white.opacity(0.05), location: 0.45),
            .init(color: .white.opacity(0.05), location: 0.6), .init(color: .white.opacity(0.18), location: 1),
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The button: on the panel, its corners 12 points round, growing and lit while
/// pressed, as Liquid Glass's are. At least 44 points a side, so an icon alone is a
/// square. `emphasis` sets it apart from the panel. `square` makes an icon the folded menu column's twin, for the corner's buttons:
/// as tall, as round, and as wide whichever icon it holds.
struct PanelButtonStyle: ButtonStyle {
    /// How a button stands out from its panel.
    enum Emphasis {
        /// The panel's ink.
        case plain
        /// The web app's cyan, for the action a panel offers first.
        case accent
        /// Filled, as the web app's primary button, for a panel's main action.
        case filled
    }

    var emphasis = Emphasis.plain
    var square = false
    @Environment(\.isEnabled) private var isEnabled
    /// Dynamic Type's scale, as the menu column's rows take it.
    @ScaledMetric(relativeTo: .body) private var scale = 1.0

    func makeBody(configuration: Configuration) -> some View {
        // The folded column: one row.
        let side = square ? PanelMetrics.row * scale : PanelMetrics.row
        let radius: CGFloat = square ? PanelMetrics.radius : 12
        configuration.label
            .padding(.horizontal, square ? 0 : 12)
            .frame(minWidth: side, minHeight: side)
            .foregroundStyle(emphasis == .filled ? .panelInk : !isEnabled ? Color(white: 0x64 / 255) : emphasis == .accent ? .panelAccent : .panelInk)
            .background(configuration.isPressed ? .white.opacity(0.18) : .clear, in: .rect(cornerRadius: radius))
            .modifier(PanelButtonSurface(filled: emphasis == .filled, radius: radius))
            // Dimmed whole, as the web app's disabled buttons are.
            .opacity(emphasis == .filled && !isEnabled ? 0.5 : 1)
            .contentShape(.rect(cornerRadius: radius))
            .scaleEffect(configuration.isPressed ? 1.08 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}

/// Under a `PanelButtonStyle`: the panel, or the web app's primary fill.
private struct PanelButtonSurface: ViewModifier {
    let filled: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        if filled {
            content.background(Color.panelPrimary, in: .rect(cornerRadius: radius))
        } else {
            content.panel(cornerRadius: radius)
        }
    }
}

/// The size scale, shared with the web app (src/css/main.css, `--toolbar-row` and on):
/// in points at the default text size, which Dynamic Type scales the rows by. A finger
/// gets the web app's touch sizes, a pointer on a Mac its mouse sizes.
enum PanelMetrics {
    #if os(macOS)
        /// A row, a button, and the folded menu column: the web app's for a mouse.
        static let row: CGFloat = 32
        /// A panel's corners, a card's and the info card's: the web app's 16 of 44, at 32.
        static let radius: CGFloat = 12
        /// A segmented control's track and thumb: the web app's rounded rectangle, as
        /// AppKit's own control is.
        static let segmentShape = AnyShape(.rect(cornerRadius: 6))
    #else
        /// A row, a button, and the folded menu column: the fingertip Apple's Human
        /// Interface Guidelines ask for.
        static let row: CGFloat = 44
        /// A panel's corners, a card's and the info card's.
        static let radius: CGFloat = 16
        /// A segmented control's track and thumb: iOS's capsule.
        static let segmentShape = AnyShape(.capsule)
    #endif
    /// Between the menu column and its panel, and between the corner's buttons.
    static let gap: CGFloat = 8
    /// From the safe area's edge to the menu column and the corner's buttons: the
    /// gap, as the web app's, since a phone's safe area already clears the notch and
    /// the rounded corners.
    static let edge = gap
    /// From the safe area's top to what sits under the menu toggle and the corner's
    /// first button, rows that grow with the text by `scale`.
    static func underTopRow(scale: CGFloat) -> CGFloat {
        edge + row * scale + gap
    }
}

// The text sizes, shared with the web app (`--text-label` and on). On a phone and an
// iPad a size under the system's body, as the web app's on a touch screen; on a Mac,
// whose text styles run 3 to 4 points smaller, the web app's mouse sizes.
extension Font {
    #if os(macOS)
        /// A row's name: the web app's 14 px.
        static let panelLabel = Font.system(size: 14)
        /// A panel's title: 15 px.
        static let panelTitle = Font.system(size: 15)
        /// A note under a setting: 12 px.
        static let panelNote = Font.system(size: 12)
        /// A section's heading, a badge, a table's figures: 12 px.
        static let panelCaption = Font.system(size: 12)
        /// The smallest: a count, a unit.
        static let panelCaption2 = Font.system(size: 11)
        /// The info panel's name and a card's heading.
        static let panelHeadline = Font.system(size: 15, weight: .semibold)
    #elseif os(tvOS)
        // The iPhone's sizes at its default text size, for what is drawn on the globe's
        // scaled stage: tvOS's own text styles are twice them already.
        static let panelLabel = Font.system(size: 15)
        static let panelTitle = Font.system(size: 16)
        static let panelNote = Font.system(size: 13)
        static let panelCaption = Font.system(size: 12)
        static let panelCaption2 = Font.system(size: 11)
        static let panelHeadline = Font.system(size: 17, weight: .semibold)
    #else
        static let panelLabel = Font.subheadline
        static let panelTitle = Font.callout
        static let panelNote = Font.footnote
        static let panelCaption = Font.caption
        static let panelCaption2 = Font.caption2
        static let panelHeadline = Font.headline
    #endif
}
