import SatvisCore
import SwiftUI

/// The catalog's groups, each switched whole or opened to its satellites, and the way to
/// the search.
struct SatellitesPanel: View {
    let session: Session
    let chrome: TVChrome
    /// The group whose satellites are listed; nil for the groups.
    @State private var tag: String?
    /// The group's satellites, by name; nil while they load.
    @State private var entries: [CatalogEntry]?
    @FocusState private var focused: String?

    private var catalog: CatalogModel { session.catalog }

    var body: some View {
        if let tag {
            TVPanel(title: tag) {
                TVRow(title: String(localized: "All groups"), image: .lucideMenu) { self.tag = nil }
                    .focused($focused, equals: "back")
                if let entries {
                    ForEach(entries) { entry in
                        SatelliteRow(entry: entry, isActive: catalog.isShown(entry)) { show(entry) }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .task(id: tag) {
                focused = "back"
                let loaded = await catalog.entries(tagged: tag).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                // The load goes on once another group is open.
                if !Task.isCancelled {
                    entries = loaded
                }
            }
            // To the groups, rather than out of the panel.
            .onExitCommand { self.tag = nil }
        } else {
            TVPanel(title: String(localized: "Satellites")) {
                TVRow(title: String(localized: "Search"), image: .lucideSearch) { chrome.isSearching = true }
                TVRow(title: String(localized: "Clear all"), detail: "\(catalog.activeEntries.count.formatted()) shown", image: .lucideEyeOff) {
                    catalog.clearAll()
                }
                .disabled(catalog.activeEntries.isEmpty)
                TVHeading(String(localized: "Groups"))
                ForEach(catalog.tags, id: \.self) { tag in
                    groupRow(tag)
                }
            }
        }
    }

    private func groupRow(_ tag: String) -> some View {
        let counts = catalog.counts(tagged: tag)
        let isOn = catalog.activation.enabledTags.contains(tag)
        return HStack(spacing: 6) {
            TVRow(title: tag, detail: counts.total.formatted(), isOn: isOn) {
                Task { await catalog.setTag(tag, enabled: !isOn) }
            }
            Button {
                entries = nil
                self.tag = tag
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 68, height: 68)
            }
            .buttonStyle(TVButtonStyle())
            .accessibilityLabel("Satellites in \(tag)")
        }
    }

    private func show(_ entry: CatalogEntry) {
        catalog.activate(entry)
        session.select(.satellite(entry.id))
        chrome.showCard()
    }
}

extension CatalogModel {
    /// Whether a satellite is drawn: a followed one is, active or not.
    fileprivate func isShown(_ entry: CatalogEntry) -> Bool { activation.isActive(entry) || tracked == entry.id }
}

/// A satellite in a list, its orbit's colour a dot before it, filled while it is shown.
struct SatelliteRow: View {
    let entry: CatalogEntry
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Circle()
                    .strokeBorder(Color(orbitClass: entry.record.orbitClass), lineWidth: isActive ? 10 : 3)
                    .frame(width: 20, height: 20)
                Text(entry.name).font(.callout).lineLimit(1)
                Spacer(minLength: 12)
                Text(verbatim: "#\(entry.satnum)").font(.caption.monospacedDigit()).opacity(0.6)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 68)
        }
        .buttonStyle(TVButtonStyle())
        .accessibilityLabel(entry.name)
        .accessibilityValue(isActive ? "Shown" : "")
    }
}

/// The search over the whole catalog, typed or dictated.
struct SearchView: View {
    let session: Session
    let onShow: (CatalogEntry) -> Void
    @State private var query = ""
    @State private var matches: [CatalogEntry] = []

    /// As many as anyone steps through with a remote.
    private static let most = 60

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(matches) { entry in
                        SatelliteRow(entry: entry, isActive: session.catalog.isShown(entry)) { onShow(entry) }
                    }
                }
                .padding(20)
            }
            .searchable(text: $query, prompt: "Name or catalog number")
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else {
                    matches = []
                    return
                }
                // The letters typed together are one search.
                guard (try? await Task.sleep(for: .milliseconds(250))) != nil else {
                    return
                }
                let found = await session.catalog.search(text)
                if !Task.isCancelled {
                    matches = Array(found.entries.prefix(Self.most))
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
    }
}
