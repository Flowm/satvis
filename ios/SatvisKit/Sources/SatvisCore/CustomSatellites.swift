import Foundation

/// A custom satellite (ADR 0014): an element set the user pasted or opened from a
/// file, kept on the device.
public struct CustomSatellite: Sendable, Hashable, Identifiable {
    /// Its record, whose catalog id is its own (`GPRecord.isCustom`).
    public let record: GPRecord
    /// The epoch in milliseconds since 1970, as the web app's dialog lists it.
    public let epochMilliseconds: Double
    /// The element set as kept: the GP JSON object the web app keeps it as.
    let kept: [String: JSONValue]

    /// Unique among those kept: one of an existing name replaces it.
    public var id: String { record.name }

    /// The epoch to the minute in UTC, "2018-12-08 16:38", as the web app's dialog lists it.
    public var epochText: String {
        guard epochMilliseconds.isFinite else {
            return "unknown"
        }
        let utc = civilDate(epochMilliseconds: epochMilliseconds.rounded(.towardZero))
        return "\(utc.year)-\(two(utc.month))-\(two(utc.day)) \(two(utc.hour)):\(two(utc.minute))"
    }
}

/// Custom satellites (ADR 0014): what a paste parses to, the checks each element set
/// passes, and the form they are kept in. The web app's `customSatellites.ts`, held
/// to it by the parity fixtures.
public enum CustomSatellites {
    /// The tag every custom satellite carries, and the group the browser lists them under.
    public static let tag = "Custom"
    /// What a custom satellite's catalog id starts with.
    public static let idPrefix = "custom|"
    /// The most names one paste puts on the globe, which every link and bookmark of
    /// it copies: the web app's `SHOW_CAP`.
    public static let showCap = 500

    /// What a paste parses to.
    public struct Parse: Sendable, Equatable {
        /// The usable element sets.
        public var satellites: [CustomSatellite] = []
        /// Why the rest were dropped, one line each.
        public var problems: [String] = []

        public init() {}
    }

    /// OMM fields SGP4 cannot start without.
    private static let requiredOMMFields = [
        "NORAD_CAT_ID", "EPOCH", "MEAN_MOTION", "ECCENTRICITY", "INCLINATION", "RA_OF_ASC_NODE", "ARG_OF_PERICENTER", "MEAN_ANOMALY",
    ]
    /// The drag terms, which a hand-written OMM often leaves out; zero is a drag-free orbit.
    private static let dragOMMFields = ["BSTAR", "MEAN_MOTION_DOT", "MEAN_MOTION_DDOT"]

    /// TLE or 3LE text, or an OMM as JSON (CelesTrak's or Space-Track's), CSV with a
    /// header row, XML or KVN. `isTaken` names a catalog satellite a custom one may
    /// not shadow: activation goes by name.
    public static func parse(_ text: String, isTaken: (String) -> Bool = { _ in false }) -> Parse {
        var parse = Parse()
        let trimmed = JSText.trim(text)
        let pasted = PastedText.elementSets(in: trimmed) { parse.problems.append($0) }
        if pasted.isEmpty, !trimmed.isEmpty {
            parse.problems.append("No element set found: paste a TLE, or an OMM as JSON, CSV, XML or KVN")
        }
        var names = Set<String>()
        for elements in pasted.map(withDragDefaults) {
            let name = elements.name
            let checked = check(elements)
            var problem: String?
            switch checked {
            case .failure(let reason): problem = reason.text
            case .success: problem = names.contains(name) ? "is listed twice" : isTaken(name) ? "is the name of a catalog satellite; rename it" : nil
            }
            if let problem {
                let satnum = elements.satnum
                parse.problems.append("\(name.isEmpty ? "NORAD \(satnum.isEmpty ? "?" : satnum)" : name) \(problem)")
            } else if case .success(let satellite) = checked {
                names.insert(name)
                parse.satellites.append(satellite)
            }
        }
        return parse
    }

    /// Whether the name can stand in a link: a comma separates names in `sats` and
    /// `xsats`, and older links use a tilde for a space. The web app also refuses a
    /// lone surrogate, which a Swift string holds as U+FFFD: so one with a real
    /// U+FFFD, which the web app takes, is refused here.
    public static func nameFitsLink(_ name: String) -> Bool {
        !name.unicodeScalars.contains { $0 == "," || $0 == "~" || $0 == "\u{FFFD}" }
    }

    /// The satellites as kept: a GP payload, as the web app keeps them.
    public static func encode(_ satellites: [CustomSatellite]) -> Data {
        (try? JSONEncoder().encode(satellites.map { JSONValue.object($0.kept) })) ?? Data("[]".utf8)
    }

    /// The satellites `encode` kept, each checked when it was added; any this build
    /// cannot read again is left out.
    public static func decode(_ data: Data) -> [CustomSatellite] {
        PastedText.jsonPayload(String(decoding: data, as: UTF8.self)) { _ in }.compactMap { try? satellite($0).get() }
    }

    /// Why an element set cannot be added.
    enum Problem: Error {
        case noName, nameUnfitForLinks, doesNotPropagate
        case lacks([String])

        var text: String {
            switch self {
            case .noName: "has no name"
            case .nameUnfitForLinks: "needs a valid Unicode name without commas or tildes"
            case .lacks(let fields): "lacks \(fields.joined(separator: ", "))"
            case .doesNotPropagate: "does not propagate: check its numbers"
            }
        }
    }

    /// Zero for each drag term an OMM leaves out or empty.
    private static func withDragDefaults(_ elements: PastedElements) -> PastedElements {
        guard case .omm(var fields) = elements else {
            return elements
        }
        for field in dragOMMFields where fields[field] == nil || fields[field] == .string("") {
            fields[field] = .number(0)
        }
        return .omm(fields)
    }

    /// The satellite, or why it cannot be added: `problemOf`.
    private static func check(_ elements: PastedElements) -> Result<CustomSatellite, Problem> {
        if elements.name.isEmpty {
            return .failure(.noName)
        }
        if !nameFitsLink(elements.name) {
            return .failure(.nameUnfitForLinks)
        }
        if case .omm(let fields) = elements {
            let missing = requiredOMMFields.filter { fields[$0] == nil || fields[$0] == .string("") }
            if !missing.isEmpty {
                return .failure(.lacks(missing))
            }
        }
        return satellite(elements).flatMap { satellite in
            guard let propagator = try? SGP4Propagator(satellite.record.meanElements), let state = try? propagator.state(minutesSinceEpoch: 0),
                state.position.x.isFinite, state.position.y.isFinite, state.position.z.isFinite
            else {
                return .failure(.doesNotPropagate)
            }
            return .success(satellite)
        }
    }

    /// The element set read as satellite.js reads it, `twoline2satrec` or
    /// `json2satrec`. Its epoch has to be one: SGP4 starts a near-Earth orbit at its
    /// epoch without it, and then propagates it to no instant.
    private static func satellite(_ elements: PastedElements) -> Result<CustomSatellite, Problem> {
        switch elements {
        case .tle(let name, let line1, let line2):
            guard let (meanElements, epoch) = tleElements(line1: line1, line2: line2) else {
                return .failure(.doesNotPropagate)
            }
            let record = GPRecord(name: name, elements: .tle(line1: line1, line2: line2), meanElements: meanElements, metadata: [:], isCustom: true)
            return .success(
                CustomSatellite(
                    record: record, epochMilliseconds: epoch,
                    kept: ["OBJECT_NAME": .string(name), "TLE_LINE1": .string(line1), "TLE_LINE2": .string(line2)]))
        case .omm(let fields):
            // json2satrec throws on an EPOCH that is no string and a null NORAD_CAT_ID.
            guard case .string(let epoch)? = fields["EPOCH"], let noradCatID = fields["NORAD_CAT_ID"], noradCatID != .null,
                let iso = CustomEpoch.canonical(epoch.unicodeScalars.last == "Z" ? epoch : epoch + "Z"), let epochMilliseconds = utcMilliseconds(iso: iso),
                let meanElements = MeanElements(
                    ommEpoch: iso,
                    meanMotion: JSText.number(fields["MEAN_MOTION"]),
                    eccentricity: JSText.number(fields["ECCENTRICITY"]),
                    inclination: JSText.number(fields["INCLINATION"]),
                    raOfAscNode: JSText.number(fields["RA_OF_ASC_NODE"]),
                    argOfPericenter: JSText.number(fields["ARG_OF_PERICENTER"]),
                    meanAnomaly: JSText.number(fields["MEAN_ANOMALY"]),
                    bstar: JSText.number(fields["BSTAR"]),
                    meanMotionDot: unreadDrag(JSText.number(fields["MEAN_MOTION_DOT"])),
                    meanMotionDDot: unreadDrag(JSText.number(fields["MEAN_MOTION_DDOT"])))
            else {
                return .failure(.doesNotPropagate)
            }
            let record = GPRecord(
                name: elements.name, elements: .omm(objectID: fields["OBJECT_ID"]?.string, noradCatID: JSText.string(noradCatID)),
                meanElements: meanElements, metadata: [:], isCustom: true)
            return .success(CustomSatellite(record: record, epochMilliseconds: epochMilliseconds, kept: fields))
        }
    }

    /// A mean motion derivative SGP4 never reads, zero where it is no number:
    /// satellite.js propagates past a NaN there, and a NaN would make the record
    /// unequal to itself.
    private static func unreadDrag(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }

    /// `twoline2satrec`'s reading of the fixed columns, by `Number`, and the epoch in
    /// milliseconds as the web app's `epochMsOf` reads it.
    private static func tleElements(line1: String, line2: String) -> (MeanElements, Double)? {
        let one = Array(line1.utf16)
        let two = Array(line2.utf16)
        func number(_ line: [UInt16], _ start: Int, _ end: Int) -> Double {
            JSText.number(JSText.substring(line, start, end))
        }
        func exponential(_ start: Int) -> Double {
            JSText.number(
                "\(JSText.substring(one, start, start + 1)).\(JSText.substring(one, start + 1, start + 6))E\(JSText.substring(one, start + 6, start + 8))")
        }
        let twoDigitYear = number(one, 18, 20)
        let dayOfYear = number(one, 20, 32)
        let eccentricity = JSText.number(
            "." + String(String.UnicodeScalarView(JSText.substring(two, 26, 33).unicodeScalars.map { JSText.isSpace($0) ? "0" : $0 })))
        let numbers = (
            meanMotion: number(two, 52, 63), eccentricity: eccentricity, inclination: number(two, 8, 16), raOfAscNode: number(two, 17, 25),
            argOfPericenter: number(two, 34, 42), meanAnomaly: number(two, 43, 51), bstar: exponential(53)
        )
        // A year with a fraction, which satellite.js takes, has no Julian date here;
        // a day past a trillion would trap on its way to one.
        guard twoDigitYear.isFinite, twoDigitYear.rounded() == twoDigitYear, abs(twoDigitYear) < 1e6, dayOfYear.isFinite, abs(dayOfYear) < 1e12,
            [
                numbers.meanMotion, numbers.eccentricity, numbers.inclination, numbers.raOfAscNode, numbers.argOfPericenter, numbers.meanAnomaly,
                numbers.bstar,
            ].allSatisfy(\.isFinite)
        else {
            return nil
        }
        let year = Int(twoDigitYear) < 57 ? Int(twoDigitYear) + 2000 : Int(twoDigitYear) + 1900
        let elements = MeanElements(
            epoch: MeanElements.Epoch(year: year, dayOfYear: dayOfYear), meanMotion: numbers.meanMotion, eccentricity: numbers.eccentricity,
            inclination: numbers.inclination, raOfAscNode: numbers.raOfAscNode, argOfPericenter: numbers.argOfPericenter, meanAnomaly: numbers.meanAnomaly,
            bstar: numbers.bstar, meanMotionDot: unreadDrag(number(one, 33, 43)), meanMotionDDot: unreadDrag(exponential(44)))
        let epoch = Double(daysFromCivil(year: year, month: 1, day: 1)) * msPerDay + (dayOfYear - 1) * msPerDay
        return (elements, epoch)
    }
}

/// The epochs a JavaScript Date reads, as `json2satrec` hands it one with a `Z`
/// appended: the date, in full or cut short, then the time, with or without its
/// seconds and their fraction, after a `T` or, as V8 also takes, a space.
enum CustomEpoch {
    /// `YYYY-MM-DDTHH:MM:SS[.fraction]Z`, which `MeanElements(ommEpoch:)` reads as
    /// the Date would, its fraction's digits past the millisecond included; nil for
    /// what the Date refuses, and for a year outside 1 to 9999, which it takes.
    static func canonical(_ text: String) -> String? {
        var scalars = Array(text.unicodeScalars)
        guard scalars.last == "Z" else {
            return nil
        }
        scalars.removeLast()
        var index = 0
        func digits(_ count: Int) -> Int? {
            guard index + count <= scalars.count, scalars[index..<index + count].allSatisfy({ ("0"..."9").contains($0) }) else {
                return nil
            }
            defer { index += count }
            return Int(String(String.UnicodeScalarView(scalars[index..<index + count])))
        }
        func skip(_ scalar: Unicode.Scalar) -> Bool {
            guard index < scalars.count, scalars[index] == scalar else {
                return false
            }
            index += 1
            return true
        }
        guard let year = digits(4), (1...9999).contains(year) else {
            return nil
        }
        var month = 1
        var day = 1
        var fullDate = false
        if skip("-") {
            guard let value = digits(2) else { return nil }
            month = value
            if skip("-") {
                guard let value = digits(2) else { return nil }
                day = value
                fullDate = true
            }
        }
        var (hour, minute, second, fraction) = (0, 0, 0, "")
        if index < scalars.count {
            if scalars[index] == "T" || scalars[index] == "t" {
                index += 1
            } else if fullDate, scalars[index] == " " || scalars[index] == "\t" {
                while index < scalars.count, scalars[index] == " " || scalars[index] == "\t" {
                    index += 1
                }
            } else {
                return nil
            }
            guard let hours = digits(2), skip(":"), let minutes = digits(2) else {
                return nil
            }
            (hour, minute) = (hours, minutes)
            if skip(":") {
                guard let seconds = digits(2) else { return nil }
                second = seconds
                if skip(".") {
                    let start = index
                    while index < scalars.count, ("0"..."9").contains(scalars[index]) {
                        index += 1
                    }
                    guard index > start else { return nil }
                    fraction = String(String.UnicodeScalarView(scalars[start..<index]))
                }
            }
        }
        // Hour 24 is the next midnight, and only it.
        guard index == scalars.count, (1...12).contains(month), (1...31).contains(day), (0...24).contains(hour), (0...59).contains(minute),
            (0...59).contains(second), hour < 24 || (minute == 0 && second == 0 && fraction.allSatisfy { $0 == "0" })
        else {
            return nil
        }
        let date = "\(String(format: "%04d", year))-\(two(month))-\(two(day))T\(two(hour)):\(two(minute)):\(two(second))"
        return date + (fraction.isEmpty ? "" : ".\(fraction)") + "Z"
    }
}
