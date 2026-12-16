import SatvisCore
import SwiftUI
import UniformTypeIdentifiers

/// The web app's custom satellites dialog (ADR 0014, `CatalogCustomDialog.vue`):
/// element sets pasted, opened from a file or dropped on it, what of them Add would
/// add and why the rest would not be, and the device's own, each removable.
struct CustomSatellitesView: View {
    let catalog: CatalogModel
    /// Called with what Add added, once it is on the globe.
    let onAdded: ([CustomSatellite]) -> Void
    @Environment(\.dismiss) private var dismiss
    /// What is pasted or read from a file.
    @State private var text = ""
    @State private var parse = CustomSatellites.Parse()
    /// The text `parse` was made of: Add waits for the one on screen.
    @State private var parsedText = ""
    /// Every group loading, whose names a custom satellite may not take.
    @State private var isLoading = true
    @State private var isImporting = false
    @State private var isDropTarget = false
    /// The box's height, which grows with the text size as its placeholder does.
    @ScaledMetric(relativeTo: .footnote) private var editorHeight: CGFloat = 120

    /// A 3LE, to show the shape of one.
    private static let placeholder = """
        MY SATELLITE
        1 25544U 98067A   18342.69352573  .00002284  00000-0  41838-4 0  9992
        2 25544  51.6407 229.0798 0005166 124.8351 329.3296 15.54069892145658
        """

    /// The web app's `.txt,.tle,.3le,.json,.csv,.xml,.kvn,text/*`.
    private static let fileTypes: [UTType] = [.text, .json, .commaSeparatedText, .xml] + ["tle", "3le", "kvn"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    editor
                    actions
                } header: {
                    // A Mac's list header keeps to one line, which cut this at "KV…".
                    Text("Paste a TLE, with or without its name line, or an OMM as JSON, CSV, XML or KVN. Several at once are fine.")
                        .textCase(nil)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                } footer: {
                    if catalog.customSatellites.isEmpty {
                        note
                    }
                }
                if !parse.problems.isEmpty {
                    Section {
                        ForEach(Array(parse.problems.enumerated()), id: \.offset) { _, problem in
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .font(.panelNote)
                                .foregroundStyle(Color.panelAmber)
                        }
                    }
                }
                if !parse.satellites.isEmpty {
                    let stored = Set(catalog.customSatellites.map(\.id))
                    Section {
                        ForEach(parse.satellites.prefix(CustomSatellites.showCap)) { satellite in
                            CustomSatelliteRow(satellite: satellite, replaces: stored.contains(satellite.id))
                        }
                    } header: {
                        Text("Ready to add")
                    } footer: {
                        more(parse.satellites.count, joining: true)
                    }
                }
                if !catalog.customSatellites.isEmpty {
                    Section {
                        ForEach(catalog.customSatellites.prefix(CustomSatellites.showCap)) { satellite in
                            CustomSatelliteRow(satellite: satellite) { catalog.removeCustom(named: satellite.record.name) }
                        }
                    } header: {
                        Text("On this device")
                    } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            more(catalog.customSatellites.count, joining: false)
                            note
                        }
                    }
                }
            }
            .panelSheet()
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: PanelMetrics.radius)
                        .strokeBorder(Color.panelAccent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Custom satellites")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
            // A Mac's sheet is as large as its content asks, and a list asks for little.
            .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 600)
        #endif
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.fileTypes) { result in
            if case .success(let url) = result {
                read(url)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else {
                return false
            }
            read(url)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .task {
            await catalog.loadAll()
            isLoading = false
        }
        .task(id: ParseInput(text: text, isLoading: isLoading)) {
            // As the browser's search: no parse per keystroke.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else {
                return
            }
            let (text, snapshot) = (text, catalog.catalog)
            // Each element set is set up for SGP4, and a pasted catalog holds thousands.
            let parsed = await Task.detached(priority: .userInitiated) {
                let taken = Set(snapshot.entries.values.lazy.filter { !$0.record.isCustom }.map(\.name))
                return CustomSatellites.parse(text) { taken.contains($0) }
            }.value
            guard !Task.isCancelled else {
                return
            }
            parse = parsed
            parsedText = text
        }
    }

    /// Open a file, the catalog loading, and Add, which keeps its words on one line
    /// before Open a file does.
    private var actions: some View {
        HStack(spacing: 12) {
            Button("Open a file", systemImage: "arrow.up.doc") { isImporting = true }
                .buttonStyle(.borderless)
            Spacer(minLength: 0)
            if isLoading {
                // The web app's "Loading the catalog…": its words wrapped both buttons on a phone.
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading the catalog…")
                    .tooltip("Loading the catalog…")
            }
            Button(addLabel, systemImage: "plus", action: add)
                .buttonStyle(PanelButtonStyle(emphasis: .filled))
                .layoutPriority(1)
                .disabled(isLoading || parsedText != text || parse.satellites.isEmpty)
        }
        .font(.panelLabel)
    }

    private var editor: some View {
        TextEditor(text: $text)
            .font(Self.editorFont)
            .autocorrectionDisabled()
            .noAutocapitalization()
            .scrollContentBackground(.hidden)
            .frame(minHeight: editorHeight, maxHeight: editorHeight * 2)
            .accessibilityLabel("Element sets")
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(Self.placeholder)
                        .font(Self.editorFont)
                        .foregroundStyle(.tertiary)
                        // Where the text view sets its first line.
                        #if os(macOS)
                            .padding(.leading, 5)
                        #else
                            .padding(.top, 8)
                            .padding(.leading, 5)
                        #endif
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private static let editorFont = Font.system(.footnote, design: .monospaced)

    /// "Add to the globe", with the count when there are several.
    private var addLabel: String {
        let count = parse.satellites.count
        return count > 1 ? String(localized: "Add \(Formats.integer(count)) to the globe") : String(localized: "Add to the globe")
    }

    private var note: some View {
        Text("Kept on this device only.")
    }

    /// How many a list leaves out past the cap; for what Add would add, that the
    /// globe shows no more.
    @ViewBuilder private func more(_ count: Int, joining: Bool) -> some View {
        if count > CustomSatellites.showCap {
            let more = Formats.integer(count - CustomSatellites.showCap)
            if joining {
                Text("And \(more) more. All join the catalog; the globe shows the first \(CustomSatellites.showCap).")
            } else {
                Text("And \(more) more.")
            }
        }
    }

    /// Into the catalog, and onto the globe by name, as every activation writer does.
    private func add() {
        let added = parse.satellites
        catalog.addCustom(added)
        text = ""
        onAdded(added)
    }

    /// Puts the file's text in the box, read off the main thread.
    private func read(_ url: URL) {
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> String? in
                let accessing = url.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                return (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
            }.value
            if let read {
                text = read
            }
        }
    }

    /// What a parse is made from.
    private struct ParseInput: Equatable {
        var text: String
        var isLoading: Bool
    }
}

/// A custom satellite as the dialog lists it: its orbit class's colour, its name,
/// NORAD id, class and epoch, and whether it replaces one kept or the way to remove it.
private struct CustomSatelliteRow: View {
    let satellite: CustomSatellite
    var replaces = false
    var onRemove: (() -> Void)?

    var body: some View {
        let record = satellite.record
        HStack(spacing: 8) {
            Circle()
                .fill(Color(orbitClass: record.orbitClass))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.name)
                    .lineLimit(1)
                Text("\(record.satnum) · \(record.orbitClass.rawValue) · epoch \(satellite.epochText)")
                    .font(.panelCaption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if replaces {
                Text("replaces")
                    .font(.panelCaption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.panelRaised, in: .capsule)
            }
            if let onRemove {
                Button("Remove \(record.name)", systemImage: "trash", action: onRemove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .tooltip("Remove \(record.name)")
            }
        }
    }
}
