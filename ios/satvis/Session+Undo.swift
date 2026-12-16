import Foundation
import SatvisCore

extension Session {
    /// A link begins to open, before it changes anything: what is shown meanwhile is no step.
    func beginOpening(makingStep: Bool) {
        if opening == 0 {
            history.beginOpening(at: ViewerClock.real())
        }
        opening += 1
        openingMakesStep = makingStep
    }

    /// Once every link being opened is shown, one step back to the view they left. A
    /// benchmark's scenes are not the user's: its end opens the view it ran from again.
    func endOpening() {
        opening -= 1
        guard opening == 0, !benchmark.isRunning else {
            return
        }
        register(history.endOpening(link(sharing: false, withTime: false), clock: clock.clock, makesStep: openingMakesStep))
    }

    /// What a link shows once its catalog or the location comes, as part of its step.
    func joinOpenedStep() {
        guard opening == 0, !benchmark.isRunning else {
            return
        }
        _ = history.record(link(sharing: false, withTime: false), clock: clock.clock, at: ViewerClock.real())
    }

    /// Each change to the view, as the web app pushes a history entry (ADR 0001, Writing).
    func watchHistory() async {
        for await (view, clock) in Observations({ (self.link(sharing: false, withTime: false), self.clock.clock) }) {
            guard started, opening == 0, !benchmark.isRunning else {
                continue
            }
            register(history.record(view, clock: clock, at: ViewerClock.real(), saved: passes.saved.map(LinkStation.init)))
        }
    }

    /// Keeps `step` with the undo manager, named for its menu item ("Undo Track").
    private func register(_ step: ViewHistory.Step?) {
        guard let step, let undoManager else {
            return
        }
        undoManager.registerUndo(withTarget: self) { session in
            session.restore(step)
        }
        undoManager.setActionName(step.name)
    }

    /// Opens `step` as a link, its stations as unsaved visits (ADR 0009), and registers Redo.
    private func restore(_ step: ViewHistory.Step) {
        register(ViewHistory.Step(link: link(sharing: false), name: step.name))
        beginOpening(makingStep: false)
        Task { await apply(step.link) }
    }
}
