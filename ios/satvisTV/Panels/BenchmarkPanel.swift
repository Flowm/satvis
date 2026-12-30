import SatvisCore
import SatvisRender
import SwiftUI

/// The benchmark (ADR 0016) on a TV: the iPhone's scenes and sweeps, a sweep one of the
/// web console's by name as there are no numbers to type. Each run also prints its report,
/// for `devicectl --console`, as there is no clipboard to take it from.
struct BenchmarkPanel: View {
    let session: Session
    @State private var tab = Benchmark.Tab.scenes

    private var benchmark: Benchmark { session.benchmark }

    static let width: CGFloat = 980

    var body: some View {
        TVPanel(title: String(localized: "Benchmark"), width: Self.width) {
            status
            // One button, so the focus stays on it as a run starts and ends; never disabled,
            // or it could not take the focus before the scenes have come.
            TVRow(title: benchmark.isRunning ? String(localized: "Cancel") : String(localized: "Run"), image: .lucideGauge) {
                if benchmark.isRunning {
                    benchmark.cancel()
                } else if planned > 0 {
                    run()
                }
            }
            if canSend {
                TVRow(title: benchmark.submitted ? String(localized: "Sent") : String(localized: "Send results"), image: .lucideChartColumn) {
                    benchmark.submit(with: session.analytics)
                }
                .disabled(benchmark.submitted)
            }
            tabs
            switch tab {
            case .scenes: scenes
            case .sweep: sweeps
            }
            TVNote(tab == .scenes ? benchmark.sendNote(session.analytics) : String(localized: "Times in ms a frame, load in % busy, memory in MB."))
        }
        // A run, from a launch too, shows on its own tab.
        .onChange(of: benchmark.sweep.isRunning, initial: true) { _, sweeping in
            if sweeping {
                tab = .sweep
                benchmark.sweepSpec = benchmark.sweep.run?.spec ?? benchmark.sweepSpec
            }
        }
        .onChange(of: benchmark.phase.scene != nil, initial: true) { _, running in
            if running {
                tab = .scenes
            }
        }
        // The iPhone's own to start with, which is none of the rows here.
        .onAppear {
            if !SweepPlan.named.values.contains(benchmark.sweepSpec), let quick = SweepPlan.named["quick"] {
                benchmark.sweepSpec = quick
            }
        }
    }

    private var status: some View {
        // Once a second, for the time left.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let (status, progress) = benchmark.status(tab: tab, on: session, at: context.date)
            VStack(alignment: .leading, spacing: 10) {
                Text(status.line)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("Benchmark status")
                ProgressView(value: progress ?? 0).opacity(progress == nil ? 0 : 1)
            }
            .padding(.horizontal, 20)
        }
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            ForEach(Benchmark.Tab.allCases, id: \.self) { tab in
                Button {
                    self.tab = tab
                } label: {
                    Text(tab.rawValue).font(.caption).frame(maxWidth: .infinity, minHeight: 54)
                }
                .buttonStyle(TVButtonStyle(isOn: self.tab == tab))
                .accessibilityAddTraits(self.tab == tab ? .isSelected : [])
            }
        }
        .padding(.top, 8)
        .disabled(benchmark.isRunning)
    }

    // MARK: Scenes

    private var selected: [String] { benchmark.selection ?? benchmark.listedScenes(on: session).map(\.id) }

    /// The scenes, each ticked to run and filled as it is measured.
    @ViewBuilder private var scenes: some View {
        BenchmarkRow.header(String(localized: "Scene"))
        ForEach(benchmark.sceneRows(on: session)) { row in
            BenchmarkRow(
                title: row.name, detail: row.phase ?? row.result.map(Self.detail) ?? "", isCurrent: row.phase != nil,
                isOn: row.isRepeat ? nil : selected.contains(row.id), values: row.result.map(Self.values)
            ) {
                guard !benchmark.isRunning, !row.isRepeat else {
                    return
                }
                let next = selected.contains(row.id) ? selected.filter { $0 != row.id } : selected + [row.id]
                let ids = benchmark.listedScenes(on: session).map(\.id)
                // In the served order, which a run takes them in; nil for all of them.
                benchmark.selection = next.count == ids.count ? nil : ids.filter(next.contains)
            }
        }
    }

    private static func values(_ result: BenchmarkResult) -> [String] {
        let summary = result.summary
        return [
            BenchmarkFormat.number(summary.framesPerSecond, 1), BenchmarkFormat.number(summary.cpu, 1), BenchmarkFormat.number(summary.gpu, 1),
            BenchmarkFormat.load(summary.load, cpuBusy: summary.cpuBusy), result.memoryMegabytes.map(String.init) ?? "–",
        ]
    }

    /// What the iPhone's table opens a row for, the parts that say whether a frame was late.
    private static func detail(_ result: BenchmarkResult) -> String {
        let summary = result.summary
        return "\(result.satellites.formatted()) satellites · p95 \(BenchmarkFormat.number(summary.cpuP95, 1)) CPU, \(BenchmarkFormat.number(summary.gpuP95, 1)) GPU · "
            + "\(BenchmarkFormat.percent(summary.overBudget)) over budget\(result.timedOut ? " · timed out" : "")"
    }

    // MARK: Sweeps

    /// The named sweeps, in the order they grow.
    private static let named = [
        ("quick", String(localized: "Quick")), ("run", String(localized: "Each component alone")),
        ("cumulative", String(localized: "Components added up")), ("clock", String(localized: "Faster clocks")),
    ]

    @ViewBuilder private var sweeps: some View {
        TVHeading(String(localized: "Measure"))
        ForEach(Self.named, id: \.0) { id, name in
            if let spec = SweepPlan.named[id] {
                TVRow(title: name, detail: "\(SweepPlan.steps(spec).count) steps", isOn: benchmark.sweepSpec == spec) { benchmark.sweepSpec = spec }
                    .disabled(benchmark.isRunning)
            }
        }
        if let run = benchmark.sweep.run {
            BenchmarkRow.header(String(localized: "Satellites"))
            ForEach(Array(run.results.enumerated()), id: \.offset) { _, result in
                BenchmarkRow(
                    title: result.visible.formatted(),
                    detail: result.components.joined(separator: ", ") + (result.clock == 1 ? "" : " · ×\(result.clock.formatted())") + (result.repeat ? " (repeat)" : ""),
                    isCurrent: false, isOn: nil,
                    values: [
                        BenchmarkFormat.number(result.fps, 1), BenchmarkFormat.number(result.cpuMs, 1), BenchmarkFormat.number(result.gpuMs, 1),
                        BenchmarkFormat.load(result.loadPct, cpuBusy: result.cpuBusyPct), BenchmarkFormat.number(result.footprintMb, 0),
                    ]
                ) {}
            }
        }
    }

    // MARK: Running

    /// The steps Run would take.
    private var planned: Int {
        switch tab {
        case .scenes: Benchmark.plan(benchmark.listedScenes(on: session), selection: benchmark.selection).count
        case .sweep: SweepPlan.steps(benchmark.sweepSpec).count
        }
    }

    /// Whether there is a run to send that may be sent.
    private var canSend: Bool { tab == .scenes && benchmark.phase == .done && session.analytics.isSharing }

    private func run() {
        switch tab {
        case .scenes: benchmark.start(on: session, only: benchmark.selection ?? [], prints: true)
        case .sweep: benchmark.startSweep(benchmark.sweepSpec, on: session, prints: true)
        }
    }
}

/// A line of the benchmark's table, which takes the focus so the panel scrolls to it.
private struct BenchmarkRow: View {
    let title: String
    let detail: String
    /// Whether the run is on it.
    let isCurrent: Bool
    /// Whether it is ticked to run; nil for a row that is no choice.
    let isOn: Bool?
    /// The figures, in `columns`' order; nil before it has been measured.
    let values: [String]?
    let action: () -> Void

    /// Load, not a frame time, beside the frame rate, as on the iPhone: a paced scene's
    /// frame rate is low by design.
    private static let columns: [(title: String, width: CGFloat)] = [("fps", 84), ("CPU", 74), ("GPU", 74), ("Load", 90), ("MB", 84)]

    static func header(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(columns, id: \.title) { Text($0.title).frame(width: $0.width, alignment: .trailing) }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let isOn {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 28)).opacity(isOn ? 1 : 0.35)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(isCurrent ? .semibold : .regular))
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 20)).opacity(0.65)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(Array(Self.columns.enumerated()), id: \.offset) { index, column in
                    Text(values?[index] ?? "–").frame(width: column.width, alignment: .trailing)
                }
                .font(.caption.monospacedDigit())
                .opacity(values == nil ? 0.4 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 74)
        }
        .buttonStyle(TVButtonStyle(isOn: isCurrent, radius: 14))
        .accessibilityLabel(title)
        .accessibilityValue(values.map { $0.joined(separator: ", ") } ?? (isOn == true ? "On" : isOn == false ? "Off" : detail))
    }
}
