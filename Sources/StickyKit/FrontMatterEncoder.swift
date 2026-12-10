/// Writes one front matter entry in the safe form. Used only for the lines a mutation owns.
enum FrontMatterEncoder {
    /// The lines for `key: value`, without terminators.
    static func lines(key: String, value: FrontMatterValue) -> [String] {
        entry(key: key, value: value, indent: 0)
    }

    private static func entry(key: String, value: FrontMatterValue, indent: Int) -> [String] {
        let isPlainKey = isSafePlain(key) && !key.contains(" ")
        let prefix = String(repeating: " ", count: indent) + (isPlainKey ? key : quoted(key)) + ":"
        if case .map(let members) = value, !members.isEmpty {
            return [prefix] + members.flatMap { entry(key: $0.key, value: $0.value, indent: indent + 2) }
        }
        return [prefix + " " + inline(value, inFlow: false)]
    }

    /// A value on one line. Inside a flow collection every string is quoted.
    private static func inline(_ value: FrontMatterValue, inFlow: Bool) -> String {
        switch value {
        case .null: return "null"
        case .bool(let bool): return bool ? "true" : "false"
        case .int(let int): return String(int)
        case .double(let double):
            if double.isNaN { return ".nan" }
            if double.isInfinite { return double < 0 ? "-.inf" : ".inf" }
            return String(double)
        case .string(let string):
            return inFlow || !isSafePlain(string) ? quoted(string) : string
        case .list(let items):
            return "[" + items.map { inline($0, inFlow: true) }.joined(separator: ", ") + "]"
        case .map(let members):
            let pairs = members.map { quoted($0.key) + ": " + inline($0.value, inFlow: true) }
            return "{" + pairs.joined(separator: ", ") + "}"
        }
    }

    private static let reservedWords: Set<String> = ["null", "true", "false", "yes", "no", "on", "off", "y", "n"]

    /// True when a string reads back as the same string without quotes, in any YAML version.
    static func isSafePlain(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, let last = scalars.last else { return false }
        guard first.properties.isAlphabetic || first == "_", last != " " else { return false }
        guard !reservedWords.contains(text.lowercased()) else { return false }
        return scalars.allSatisfy { scalar in
            scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || " _-./".unicodeScalars.contains(scalar)
        }
    }

    /// A YAML double-quoted scalar.
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            case "\u{85}", "\u{2028}", "\u{2029}", "\u{FEFF}":
                result += "\\u" + hex(scalar.value, digits: 4)
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    result += "\\x" + hex(scalar.value, digits: 2)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }

    private static func hex(_ value: UInt32, digits: Int) -> String {
        let text = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}
