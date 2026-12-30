import SatvisCore

/// The figures of a report row as the tables show them: blanks as a dash.
enum BenchmarkFormat {
    /// To `digits` places.
    static func number(_ value: Double?, _ digits: Int) -> String {
        value.map { Formats.fixed($0, digits) } ?? "–"
    }

    /// A report cell to `digits` places; a dash for anything but a number.
    static func number(_ value: JSONValue?, _ digits: Int) -> String {
        Self.number(double(value), digits)
    }

    /// A report cell's number.
    static func double(_ value: JSONValue?) -> Double? {
        if case .number(let number) = value {
            return number
        }
        return nil
    }

    /// Load in whole percent, or at least the CPU's share where the GPU's is unknown,
    /// as in the simulator; `unit` follows a figure, not the dash.
    static func load(_ load: Double?, cpuBusy: Double?, unit: String = "") -> String {
        if let load {
            return "\(Formats.fixed(load, 0))\(unit)"
        }
        return cpuBusy.map { "≥ \(Formats.fixed($0, 0))\(unit)" } ?? "–"
    }

    /// Text as it is, a number to 2 places unless whole; blank otherwise.
    static func string(_ value: JSONValue?) -> String {
        switch value {
        case .string(let text): text
        case .number(let figure): number(figure, figure == figure.rounded() ? 0 : 2)
        default: ""
        }
    }

    /// Whole percent.
    static func percent(_ value: Double?) -> String {
        value.map { "\(Formats.fixed($0, 0)) %" } ?? "–"
    }

    /// A change in percent, with its sign.
    static func signedPercent(_ value: Double) -> String {
        "\(value > 0 ? "+" : "")\(Formats.fixed(value, 1)) %"
    }
}
