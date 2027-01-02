import SatvisCore

/// Whose passes a panel lists: one satellite's over every station, or every active
/// satellite's over one station.
enum PassSubject {
    case satellite(CatalogEntry)
    case station(GroundStation, [CatalogEntry])
}

extension PassSubject {
    /// The passes so far, whether that is all of them, and for a station, how
    /// many of its satellites are done.
    func passes(in model: PassModel, at now: Double) -> (passes: [Pass], settled: Bool, progress: (done: Int, total: Int)?) {
        switch self {
        case .satellite(let entry):
            guard let passes = model.passes(of: entry.id, at: now) else {
                return ([], false, nil)
            }
            return (passes, true, nil)
        case .station(let station, let entries):
            let answer = model.passes(over: station, of: entries, from: now)
            return (answer.passes, answer.settled, (answer.predicted, entries.count))
        }
    }
}
