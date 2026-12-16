import Foundation

// The web app's readers of pasted element sets (`customSatellites.ts`, and `gp.ts`'s
// `parseGpPayload`), in JavaScript's terms: its white space, line breaks, `Number`
// and `String`. They walk Unicode scalars where JavaScript walks UTF-16 code units,
// which reads every text the same but a lone surrogate, which a Swift string holds
// as U+FFFD.

/// An element set as a paste gives it, before it is checked: the web app's `GpRecord`.
enum PastedElements: Equatable {
    case tle(name: String, line1: String, line2: String)
    /// An OMM's fields as given, its `metadata` lifted out.
    case omm([String: JSONValue])

    /// `recordName`.
    var name: String {
        switch self {
        case .tle(let name, _, _): name
        case .omm(let fields): JSText.trim(fields["OBJECT_NAME"]?.string ?? "")
        }
    }

    /// `recordSatnum`.
    var satnum: String {
        switch self {
        case .tle(_, let line1, _): JSText.normalizedSatnum(JSText.satnumField(line1))
        case .omm(let fields): JSText.normalizedSatnum(fields["NORAD_CAT_ID"].map { $0 == .null ? "" : JSText.string($0) } ?? "")
        }
    }
}

/// Text in JavaScript's terms.
enum JSText {
    /// `\s`, and what `trim` drops: white space and line terminators.
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    /// Past the `\s` run at `start`: its end, or `scalars.count`.
    static func skippingSpaces(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        scalars[start...].firstIndex { !isSpace($0) } ?? scalars.count
    }

    /// Back over the `\s` run that ends at `end`: its start.
    static func skippingSpaces(_ scalars: [Unicode.Scalar], before end: Int) -> Int {
        scalars[..<end].lastIndex { !isSpace($0) }.map { $0 + 1 } ?? 0
    }

    /// What `.` does not match, and `^` follows in a multiline pattern.
    static func isLineTerminator(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x0D, 0x2028, 0x2029: true
        default: false
        }
    }

    static func trim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isSpace($0) }), let last = scalars.lastIndex(where: { !isSpace($0) }) else {
            return ""
        }
        return String(scalars[first...last])
    }

    static func trimEnd(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let last = scalars.lastIndex(where: { !isSpace($0) }) else {
            return ""
        }
        return String(scalars[...last])
    }

    /// `split(/\r?\n/)`, by scalars: a Character holds "\r\n" whole.
    static func lines(_ text: String) -> [String] {
        let pieces = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        return pieces.indices.map { index in
            let piece = pieces[index]
            return String(index < pieces.count - 1 && piece.last == "\r" ? piece.dropLast() : piece)
        }
    }

    /// `Number(text)`, NaN where JavaScript's is.
    static func number(_ text: String) -> Double {
        jsNumber(trim(text)) ?? .nan
    }

    /// `Number(value)`: null is 0, a boolean 0 or 1, an array its `String`, an object NaN.
    static func number(_ value: JSONValue?) -> Double {
        switch value {
        case nil: .nan
        case .null: 0
        case .bool(let value): value ? 1 : 0
        case .number(let value): value
        case .string(let text): number(text)
        case .array: number(string(value!))
        case .object: .nan
        }
    }

    /// `String(value)`.
    static func string(_ value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case .bool(let value): value ? "true" : "false"
        case .number(let value): jsNumberString(value)
        case .string(let text): text
        case .array(let items): items.map { $0 == .null ? "" : string($0) }.joined(separator: ",")
        case .object: "[object Object]"
        }
    }

    /// `line.substring(start, end)`, in UTF-16 code units.
    static func substring(_ line: [UInt16], _ start: Int, _ end: Int) -> String {
        let lower = min(start, line.count)
        let upper = min(end, line.count)
        return String(decoding: line[lower..<max(lower, upper)], as: UTF16.self)
    }

    /// `satnumFromTleLine`: columns 3 to 7 of line 1.
    static func satnumField(_ line1: String) -> String {
        trim(substring(Array(line1.utf16), 2, 7))
    }

    /// `normalizeSatnum`: "00005" is "5", an alpha-5 designator stays as it is.
    static func normalizedSatnum(_ raw: String) -> String {
        let trimmed = trim(raw)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else {
            return trimmed
        }
        return Int(trimmed).map(String.init) ?? jsNumberString(Double(trimmed) ?? .nan)
    }
}

/// The web app's readers, a paste in, element sets and the reasons for what they skip out.
enum PastedText {
    /// `parseAnyFormat`: an OMM as XML, KVN or CSV goes through the JSON reader, so a
    /// record is the same whichever was pasted; else a GP payload, JSON or TLEs.
    static func elementSets(in text: String, warn: (String) -> Void) -> [PastedElements] {
        guard !text.isEmpty else {
            return []
        }
        let scalars = Array(text.unicodeScalars)
        let omms = scalars.first == "<" ? xmlOMMs(scalars) : hasKVNLine(scalars) ? kvnOMMs(text) : csvOMMs(text)
        guard let omms else {
            return gpPayload(text, warn: warn)
        }
        return records(omms.map { .object($0.mapValues(JSONValue.string)) }, warn: warn)
    }

    /// `parseGpPayload`.
    static func gpPayload(_ text: String, warn: (String) -> Void) -> [PastedElements] {
        switch text.unicodeScalars.first(where: { !JSText.isSpace($0) }) {
        case "[", "{":
            return jsonPayload(text, warn: warn)
        case "<":
            warn("Skipping GP payload that looks like HTML (missing group?)")
            return []
        default:
            return tleText(text, warn: warn)
        }
    }

    /// `parseJsonPayload`.
    static func jsonPayload(_ text: String, warn: (String) -> Void) -> [PastedElements] {
        guard let parsed = try? GPRecord.jsonObject(Data(withPairedSurrogates(text).utf8)), let value = JSONValue(jsonObject: parsed) else {
            warn("Failed to parse GP JSON payload")
            return []
        }
        return records(value.array ?? [value], warn: warn)
    }

    /// The records of a parsed payload.
    private static func records(_ items: [JSONValue], warn: (String) -> Void) -> [PastedElements] {
        var records: [PastedElements] = []
        for item in items {
            switch item {
            case .object(var fields):
                if let name = fields["OBJECT_NAME"], name != .null, name.string == nil {
                    warn("Skipping GP record with a non-text OBJECT_NAME")
                    continue
                }
                if case .string(let line1)? = fields["TLE_LINE1"], case .string(let line2)? = fields["TLE_LINE2"] {
                    let name = JSText.trim(fields["OBJECT_NAME"]?.string ?? "")
                    records.append(.tle(name: name.isEmpty ? JSText.satnumField(line1) : name, line1: line1, line2: line2))
                } else {
                    fields["metadata"] = nil
                    records.append(.omm(fields))
                }
            case .array(let elements):
                // Spread as an object is, by index.
                records.append(.omm(Dictionary(uniqueKeysWithValues: elements.enumerated().map { (String($0), $1) })))
            default:
                warn("Skipping unrecognized GP record")
            }
        }
        return records
    }

    /// JSON whose lone surrogate escapes are U+FFFD's: JSONSerialization refuses the
    /// whole document over one, where `JSON.parse` reads it into the string.
    static func withPairedSurrogates(_ text: String) -> String {
        guard text.contains("\\u") else {
            return text
        }
        let units = Array(text.utf16)
        func escape(at index: Int) -> UInt16? {
            guard index + 6 <= units.count, units[index] == 0x5C, units[index + 1] == 0x75 else {
                return nil
            }
            return UInt16(String(decoding: units[index + 2..<index + 6], as: UTF16.self), radix: 16)
        }
        var output: [UInt16] = []
        output.reserveCapacity(units.count)
        var index = 0
        while index < units.count {
            guard units[index] == 0x5C, index + 1 < units.count else {
                output.append(units[index])
                index += 1
                continue
            }
            guard let code = escape(at: index), (0xD800...0xDFFF).contains(code) else {
                // A backslash escapes the unit after it, another backslash among them.
                output += units[index...index + 1]
                index += 2
                continue
            }
            if code < 0xDC00, let low = escape(at: index + 6), (0xDC00...0xDFFF).contains(low) {
                output += units[index..<index + 12]
                index += 12
            } else {
                output += Array("\\uFFFD".utf16)
                index += 6
            }
        }
        return String(decoding: output, as: UTF16.self)
    }

    /// `parseTleText`: three-line blocks, or bare two-line ones named by their NORAD id.
    static func tleText(_ text: String, warn: (String) -> Void) -> [PastedElements] {
        let lines = JSText.lines(text).map(JSText.trimEnd)
        var records: [PastedElements] = []
        var index = 0
        func starts(_ line: String, _ prefix: String) -> Bool {
            line.unicodeScalars.starts(with: prefix.unicodeScalars)
        }
        while index < lines.count {
            let line = lines[index]
            if JSText.trim(line).isEmpty {
                index += 1
            } else if starts(line, "1 ") {
                let line2 = index + 1 < lines.count ? lines[index + 1] : ""
                if starts(line2, "2 ") {
                    records.append(.tle(name: JSText.satnumField(line), line1: line, line2: line2))
                    index += 2
                } else {
                    warn("Skipping malformed TLE block at line \(index + 1): line 2 missing or invalid")
                    index += 1
                }
            } else {
                let line1 = index + 1 < lines.count ? lines[index + 1] : ""
                let line2 = index + 2 < lines.count ? lines[index + 2] : ""
                if starts(line1, "1 "), starts(line2, "2 ") {
                    let name = JSText.trim(line)
                    records.append(.tle(name: starts(name, "0 ") ? String(name.unicodeScalars.dropFirst(2)) : name, line1: line1, line2: line2))
                    index += 3
                } else {
                    warn("Skipping malformed TLE block at line \(index + 1): expected name + 2 TLE lines")
                    index += 1
                }
            }
        }
        return records
    }

    // MARK: CSV

    /// CSV with a header row of OMM field names, as CelesTrak serves it; nil when the
    /// text is no such CSV.
    static func csvOMMs(_ text: String) -> [[String: String]]? {
        let lines = JSText.lines(text).filter { !JSText.trim($0).isEmpty }
        guard let header = lines.first, namesNoradID(Array(header.unicodeScalars)) else {
            return nil
        }
        let fields = cells(header)
        return lines.dropFirst().map { row in
            var omm: [String: String] = [:]
            for (index, cell) in cells(row).enumerated() {
                omm[index < fields.count ? fields[index] : ""] = cell
            }
            return omm
        }
    }

    /// `/(^|,)\s*"?NORAD_CAT_ID"?\s*(,|$)/`.
    private static func namesNoradID(_ header: [Unicode.Scalar]) -> Bool {
        let name = Array("NORAD_CAT_ID".unicodeScalars)
        func bounded(before end: Int) -> Bool {
            let index = JSText.skippingSpaces(header, before: end)
            return index == 0 || header[index - 1] == ","
        }
        func bounded(after start: Int) -> Bool {
            let index = JSText.skippingSpaces(header, from: start)
            return index == header.count || header[index] == ","
        }
        guard header.count >= name.count else {
            return false
        }
        return (0...header.count - name.count).contains { start in
            let end = start + name.count
            guard header[start..<end].elementsEqual(name) else {
                return false
            }
            let left = bounded(before: start) || (start > 0 && header[start - 1] == "\"" && bounded(before: start - 1))
            let right = bounded(after: end) || (end < header.count && header[end] == "\"" && bounded(after: end + 1))
            return left && right
        }
    }

    /// One CSV line's cells, each trimmed; a quoted cell may hold commas, and "" is a quote.
    static func cells(_ line: String) -> [String] {
        let scalars = Array(line.unicodeScalars)
        var cells: [String] = []
        var cell = String.UnicodeScalarView()
        var quoted = false
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if quoted, scalar == "\"", index + 1 < scalars.count, scalars[index + 1] == "\"" {
                cell.append("\"")
                index += 1
            } else if scalar == "\"" {
                quoted.toggle()
            } else if scalar == ",", !quoted {
                cells.append(JSText.trim(String(cell)))
                cell = String.UnicodeScalarView()
            } else {
                cell.append(scalar)
            }
            index += 1
        }
        cells.append(JSText.trim(String(cell)))
        return cells
    }

    // MARK: XML

    /// CCSDS OMM XML, one `<segment>` per satellite, read by pattern as the web app
    /// reads it: every field an OMM needs is a leaf element of plain text.
    static func xmlOMMs(_ text: [Unicode.Scalar]) -> [[String: String]] {
        let segments = segmentsOf(text)
        return (segments.isEmpty ? [text[...]] : segments).map(leafElements)
    }

    /// What follows each `<segment\b[^>]*>`, up to the next.
    private static func segmentsOf(_ text: [Unicode.Scalar]) -> [ArraySlice<Unicode.Scalar>] {
        let tag = Array("<segment".unicodeScalars)
        var bounds: [(start: Int, end: Int)] = []
        var index = 0
        while index + tag.count <= text.count {
            let after = index + tag.count
            if text[index..<after].elementsEqual(tag), after == text.count || !isWordCharacter(text[after]),
                let close = text[after...].firstIndex(of: ">")
            {
                bounds.append((index, close + 1))
                index = close + 1
            } else {
                index += 1
            }
        }
        return bounds.indices.map { text[bounds[$0].end..<($0 + 1 < bounds.count ? bounds[$0 + 1].start : text.count)] }
    }

    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "_"
    }

    /// `/<([A-Z_]+)(?:\s[^>]*)?>([^<]*)<\/\1>/g`, each value decoded and trimmed; the
    /// last of a field wins.
    private static func leafElements(_ segment: ArraySlice<Unicode.Scalar>) -> [String: String] {
        let text = Array(segment)
        func isFieldCharacter(_ scalar: Unicode.Scalar) -> Bool { ("A"..."Z").contains(scalar) || scalar == "_" }
        var fields: [String: String] = [:]
        var index = 0
        while index < text.count {
            guard text[index] == "<", let match = leafElement(in: text, at: index, isFieldCharacter) else {
                index += 1
                continue
            }
            fields[match.field] = JSText.trim(decodedXML(match.value))
            index = match.end
        }
        return fields
    }

    private static func leafElement(
        in text: [Unicode.Scalar], at start: Int, _ isFieldCharacter: (Unicode.Scalar) -> Bool
    ) -> (field: String, value: String, end: Int)? {
        var index = start + 1
        while index < text.count, isFieldCharacter(text[index]) {
            index += 1
        }
        guard index > start + 1, index < text.count else {
            return nil
        }
        let field = text[start + 1..<index]
        if JSText.isSpace(text[index]) {
            guard let close = text[index...].firstIndex(of: ">") else {
                return nil
            }
            index = close
        }
        guard text[index] == ">" else {
            return nil
        }
        let valueStart = index + 1
        let valueEnd = text[valueStart...].firstIndex(of: "<") ?? text.count
        let closing = Array("</".unicodeScalars) + field + [">"]
        guard valueEnd + closing.count <= text.count, text[valueEnd..<valueEnd + closing.count].elementsEqual(closing) else {
            return nil
        }
        var value = String.UnicodeScalarView()
        value.append(contentsOf: text[valueStart..<valueEnd])
        var name = String.UnicodeScalarView()
        name.append(contentsOf: field)
        return (String(name), String(value), valueEnd + closing.count)
    }

    /// XML's five predefined entities and numeric references; a reference past
    /// Unicode stays as written, and one to a surrogate is U+FFFD.
    static func decodedXML(_ value: String) -> String {
        guard value.contains("&") else {
            return value
        }
        let entities: [String: Unicode.Scalar] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'"]
        let scalars = Array(value.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            guard scalars[index] == "&", let semicolon = scalars[(index + 1)...].firstIndex(of: ";") else {
                output.append(scalars[index])
                index += 1
                continue
            }
            let entity = String(String.UnicodeScalarView(scalars[index + 1..<semicolon]))
            let lower = entity.lowercased()
            var decoded: Unicode.Scalar?
            var isReference = false
            if let named = entities[lower] {
                decoded = named
                isReference = true
            } else if lower.hasPrefix("#x"), lower.count > 2, lower.unicodeScalars.dropFirst(2).allSatisfy(isASCIIHexDigit) {
                isReference = true
                decoded = codePoint(String(lower.dropFirst(2)), radix: 16)
            } else if lower.hasPrefix("#"), lower.count > 1, lower.unicodeScalars.dropFirst().allSatisfy({ ("0"..."9").contains($0) }) {
                isReference = true
                decoded = codePoint(String(lower.dropFirst()), radix: 10)
            }
            guard isReference, let decoded else {
                output.append(scalars[index])
                index += 1
                continue
            }
            output.append(decoded)
            index = semicolon + 1
        }
        return String(output)
    }

    private static func isASCIIHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar) || ("a"..."f").contains(scalar)
    }

    /// The scalar a reference names: nil past U+10FFFF, U+FFFD for a surrogate.
    private static func codePoint(_ digits: String, radix: Int) -> Unicode.Scalar? {
        let significant = digits.drop { $0 == "0" }
        guard significant.count <= 8, let value = UInt32(significant.isEmpty ? "0" : significant, radix: radix), value <= 0x10FFFF else {
            return nil
        }
        return Unicode.Scalar(value) ?? "\u{FFFD}"
    }

    // MARK: KVN

    /// `/^\s*(CCSDS_OMM_VERS|NORAD_CAT_ID|MEAN_MOTION)\s*=/m`: a line no TLE or CSV
    /// has. A KVN may open with COMMENT lines, which have no `=`.
    static func hasKVNLine(_ text: [Unicode.Scalar]) -> Bool {
        let keys = ["CCSDS_OMM_VERS", "NORAD_CAT_ID", "MEAN_MOTION"].map { Array($0.unicodeScalars) }
        for start in text.indices where start == 0 || JSText.isLineTerminator(text[start - 1]) {
            let index = JSText.skippingSpaces(text, from: start)
            for key in keys where index + key.count <= text.count && text[index..<index + key.count].elementsEqual(key) {
                let after = JSText.skippingSpaces(text, from: index + key.count)
                if after < text.count, text[after] == "=" {
                    return true
                }
            }
        }
        return false
    }

    /// KVN fields whose value may end in brackets of its own, as "STARLINK-1234 [DTC]" does.
    private static let kvnNameFields: Set = ["OBJECT_NAME", "OBJECT_ID"]

    /// CCSDS OMM KVN, `KEY = value` lines, a new satellite at each `CCSDS_OMM_VERS` or
    /// field met again. A unit in brackets after a number is dropped.
    static func kvnOMMs(_ text: String) -> [[String: String]] {
        var omms: [[String: String]] = []
        for line in JSText.lines(text) {
            guard let (field, raw) = kvnField(line) else {
                continue
            }
            let value = kvnNameFields.contains(field) ? raw : withoutUnit(raw)
            if field == "CCSDS_OMM_VERS" || omms.isEmpty || omms[omms.count - 1][field] != nil {
                omms.append([:])
            }
            omms[omms.count - 1][field] = value
        }
        return omms
    }

    /// `/^\s*([A-Z_]+)\s*=\s*(.*?)\s*$/`: the value trimmed, holding no line terminator.
    private static func kvnField(_ line: String) -> (String, String)? {
        let scalars = Array(line.unicodeScalars)
        let start = JSText.skippingSpaces(scalars, from: 0)
        var index = start
        while index < scalars.count, ("A"..."Z").contains(scalars[index]) || scalars[index] == "_" {
            index += 1
        }
        let fieldEnd = index
        index = JSText.skippingSpaces(scalars, from: index)
        guard fieldEnd > start, index < scalars.count, scalars[index] == "=" else {
            return nil
        }
        let value = JSText.trim(String(String.UnicodeScalarView(scalars[(index + 1)...])))
        guard !value.unicodeScalars.contains(where: JSText.isLineTerminator) else {
            return nil
        }
        return (String(String.UnicodeScalarView(scalars[start..<fieldEnd])), value)
    }

    /// `value.replace(/\s*\[[^\]]*\]$/, "")`.
    static func withoutUnit(_ value: String) -> String {
        let scalars = Array(value.unicodeScalars)
        guard let close = scalars.indices.last, scalars[close] == "]" else {
            return value
        }
        let previous = scalars[..<close].lastIndex(of: "]") ?? -1
        guard let open = scalars[(previous + 1)..<close].firstIndex(of: "[") else {
            return value
        }
        return String(String.UnicodeScalarView(scalars[..<JSText.skippingSpaces(scalars, before: open)]))
    }
}
