import Foundation
import SatvisCore
import SatvisRender

extension Benchmark {
    /// The panel's tabs.
    enum Tab: String, CaseIterable {
        case scenes = "Scenes"
        case sweep = "Sweep"
    }

    /// The status line's state, as the web app's panel works it out
    /// (src/components/benchmark/benchmarkPanel.ts): the run going, or this tab's
    /// last run, or what a run would take; and how far the bar goes, nil before a run.
    func status(tab: Tab, on session: Session, at now: Date) -> (BenchmarkStatus, progress: Double?) {
        let sweepStepMs = SweepPlan.estimatedMilliseconds(1, perStep: SweepPlan.warmupMilliseconds + SweepPlan.sampleMilliseconds)
        func running(_ kind: BenchmarkStatus.Kind, _ phase: Phase, total: Int, stepMs: Double, started: Date?) -> (BenchmarkStatus, progress: Double?) {
            let index = phase.scene ?? 0
            let elapsed = started.map { now.timeIntervalSince($0) * 1000 } ?? 0
            let name: BenchmarkStatus.Phase =
                switch phase {
                case .settling: .settling
                case .measuring: .measuring
                default: .loading
                }
            let status = BenchmarkStatus(phase: name, kind: kind, index: index, total: total, remainingMs: max(0, Double(total - index) * stepMs - elapsed))
            return (status, (Double(index) + min(0.95, elapsed / stepMs)) / Double(max(total, 1)))
        }
        if sweep.isRunning {
            return running(.sweep, sweep.phase, total: sweep.steps.count, stepMs: sweepStepMs, started: sweep.stepStarted)
        }
        if phase.scene != nil {
            return running(.scenes, phase, total: steps.count, stepMs: BenchmarkStatus.sceneStepEstimateMs, started: stepStarted)
        }
        switch tab {
        case .scenes:
            switch phase {
            case .done: return BenchmarkStatus(phase: .done, kind: .scenes, total: steps.count, remainingMs: 0, driftPct: drift).ended
            case .cancelled: return BenchmarkStatus(phase: .cancelled, kind: .scenes, total: steps.count, remainingMs: 0, measured: results.count).ended
            default:
                let total = plannedScenes(on: session).count
                return (BenchmarkStatus(phase: .idle, kind: .scenes, total: total, remainingMs: Double(total) * BenchmarkStatus.sceneStepEstimateMs), nil)
            }
        case .sweep:
            let run = sweep.run
            switch sweep.phase {
            case .done:
                let check = run.flatMap { SweepReport.repeatChecks($0).first }
                let drift = BenchmarkStatus.shownDrift(first: check?.firstCpuMs, repeated: check?.repeatCpuMs)
                return BenchmarkStatus(phase: .done, kind: .sweep, total: sweep.steps.count, remainingMs: 0, driftPct: drift).ended
            case .cancelled:
                return BenchmarkStatus(phase: .cancelled, kind: .sweep, total: sweep.steps.count, remainingMs: 0, measured: run?.results.count ?? 0).ended
            default:
                let total = SweepPlan.steps(sweepSpec).count
                return (BenchmarkStatus(phase: .idle, kind: .sweep, total: total, remainingMs: Double(total) * sweepStepMs), nil)
            }
        }
    }

    /// The scenes a run takes from the panel: all, with the drift repeat, or the
    /// ones ticked, without.
    func plannedScenes(on session: Session) -> [BenchmarkStep] {
        if isRunning || phase == .done {
            return steps
        }
        return Self.plan(Self.served(on: session), selection: selection)
    }

    static func plan(_ scenes: [BenchmarkScene], selection: [String]?) -> [BenchmarkStep] {
        guard let selection else {
            return BenchmarkScene.plan(scenes)
        }
        // `plan` reads no ids as every scene.
        if selection.isEmpty {
            return []
        }
        return selection.count == scenes.count ? BenchmarkScene.plan(scenes) : BenchmarkScene.plan(scenes, only: selection)
    }

    /// Whether the scenes' results can be sent, or why not.
    func sendNote(_ analytics: Analytics) -> String {
        if submitted {
            return "Sent, with the device and build they depend on."
        }
        if !analytics.isSharing {
            return analytics.isAvailable ? "Turn on Share usage data under About to send results." : "This build does not send usage data."
        }
        if phase == .cancelled, !results.isEmpty {
            return "A cancelled run is kept to read, not sent."
        }
        return phase == .done ? "Sends the results with the device and build they depend on." : "Run the scenes to send their results."
    }

    /// The route's scenes, or where an index without them has replaced the one a run
    /// took them from, the run's.
    func listedScenes(on session: Session) -> [BenchmarkScene] {
        let route = Self.served(on: session)
        return route.isEmpty ? scenes : route
    }

    /// A scene in the panel's table, with its result once it has been measured.
    struct SceneRow: Identifiable {
        var id: String
        var name: String
        var isRepeat: Bool
        var result: BenchmarkResult?
        /// What the run is doing with it; nil for every scene but the one it is on.
        var phase: String?
    }

    /// The listed scenes, and the drift check once a run has one.
    func sceneRows(on session: Session) -> [SceneRow] {
        let results = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let current = phase.scene.flatMap { steps.indices.contains($0) ? steps[$0].id : nil }
        let name = phase.name
        var listed = listedScenes(on: session).map { SceneRow(id: $0.id, name: $0.name, isRepeat: false) }
        if let step = steps.first(where: \.repeat) {
            listed.append(SceneRow(id: step.id, name: "\(step.scene.name) (repeat)", isRepeat: true))
        }
        return listed.map { row in
            var row = row
            row.result = results[row.id]
            row.phase = row.id == current ? name : nil
            return row
        }
    }
}

extension Benchmark.Phase {
    /// What a run is doing, for the row it is on; nil outside one.
    var name: String? {
        switch self {
        case .loading: "Loading…"
        case .settling: "Settling…"
        case .measuring: "Measuring…"
        default: nil
        }
    }
}

extension BenchmarkStatus {
    /// A run's end, with its bar: whole, or as far as it got.
    fileprivate var ended: (BenchmarkStatus, progress: Double?) {
        (self, phase == .done ? 1 : Double(measured ?? 0) / Double(max(total, 1)))
    }
}
