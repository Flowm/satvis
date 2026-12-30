import SatvisCore
import SatvisRender
import SwiftUI

/// The benchmark panel (ADR 0016): the route's scenes and the sweep, with the same
/// options and wording as the web app's (src/components/benchmark/). A header with
/// the status line, a progress bar, and tabs locked while a run is going.
struct BenchmarkPanel: View {
    let session: Session

    @State private var tab = Benchmark.Tab.scenes
    /// How tall the body is laid out, for its scroll view to take no more; nil until measured.
    @State private var bodyHeight: CGFloat?

    private var benchmark: Benchmark { session.benchmark }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Once a second, for the time left.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let (status, progress) = benchmark.status(tab: tab, on: session, at: context.date)
                VStack(alignment: .leading, spacing: 8) {
                    header(status)
                    ProgressView(value: progress ?? 0)
                        .opacity(progress == nil ? 0 : 1)
                }
            }
            Picker("Benchmark", selection: $tab) {
                ForEach(Benchmark.Tab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .disabled(benchmark.isRunning)
            // Scrolls where the screen is shorter than the tab, as an iPhone Duo
            // open or a phone lying down is.
            ScrollView {
                switch tab {
                case .scenes: BenchmarkScenesTab(session: session)
                case .sweep: BenchmarkSweepTab(session: session)
                }
            }
            .measuresContent(height: $bodyHeight)
            .frame(maxHeight: bodyHeight)
        }
        .padding(14)
        .frame(maxWidth: 440)
        .panel()
        // A run, from a launch too, shows on its own tab.
        .onChange(of: benchmark.sweep.isRunning, initial: true) { _, sweeping in
            if sweeping {
                tab = .sweep
            }
        }
        .onChange(of: benchmark.phase.scene != nil, initial: true) { _, running in
            if running {
                tab = .scenes
            }
        }
    }

    private func header(_ status: BenchmarkStatus) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Benchmark").font(.headline)
                Text(status.line)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("Benchmark status")
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark") { session.setShowsBenchmark(false) }
                .labelStyle(.iconOnly)
                .buttonStyle(PanelButtonStyle())
        }
    }
}
