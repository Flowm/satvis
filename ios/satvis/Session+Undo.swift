import Foundation
import SatvisCore

extension Session {
    /// A link begins to open: what is shown meanwhile is no step. Before it changes
    /// anything, such as a bookmark's clock going live.
    func beginOpening(makingStep: Bool) {
        if opening == 0 {
            history.beginOpening(at: ViewerClock.real())
        }
        opening += 1
        openingMakesStep = makingStep
    }

    /// Once what every link being opened sets is shown, one step back to the view
    /// they left.
    /// A benchmark's scenes are not the user's: the view it ran from stays the one
    /// to step back to, which its end opens again.
    func endOpening() {
        opening -= 1
        guard opening == 0, !benchmark.isRunning else {
            return
        }
        register(history.endOpening(link(sharing: false, withTime: false), clock: clock.clock, makesStep: openingMakesStep))
    }

    /// What a link shows once its catalog or the location has come, as part of the
    /// step it made, not one of its own.
    func joinOpenedStep() {
        guard opening == 0, !benchmark.isRunning else {
            return
        }
        _ = history.record(link(sharing: false, withTime: false), clock: clock.clock, at: ViewerClock.real())
    }

    /// Each change to the view, the clock aside, as a step back, wherever it was
    /// made: the web app pushes a history entry for it (ADR 0001, Writing).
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

    /// Opens `step`'s view as a link opens, keeping the view it leaves as the way
    /// back, which the undo manager takes as Redo after an Undo. A link's stations
    /// come back as visits, saved only on the user's word (ADR 0009).
    private func restore(_ step: ViewHistory.Step) {
        register(ViewHistory.Step(link: link(sharing: false), name: step.name))
        beginOpening(makingStep: false)
        Task { await apply(step.link) }
    }
}
