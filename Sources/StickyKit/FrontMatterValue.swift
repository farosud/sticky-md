/// A front matter value, as read from a note or as given to `NoteDocument.set(_:to:)`.
public enum FrontMatterValue: Sendable, Equatable {
    case null
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case list([FrontMatterValue])
    case map([Member])

    /// One `key: value` pair of a map; maps keep their order.
    public struct Member: Sendable, Equatable {
        public var key: String
        public var value: FrontMatterValue

        /// Creates a map member.
        public init(key: String, value: FrontMatterValue) {
            self.key = key
            self.value = value
        }
    }

    /// The string, if this is a string.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// The bool, if this is a bool.
    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// The number as a double, if this is an int or a double.
    public var numberValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    /// The strings, if this is a list that holds only strings.
    public var stringsValue: [String]? {
        guard case .list(let items) = self else { return nil }
        var strings: [String] = []
        for item in items {
            guard case .string(let value) = item else { return nil }
            strings.append(value)
        }
        return strings
    }

    /// The value of `key`, if this is a map that has it (the last one wins, as in the front matter itself).
    public subscript(key: String) -> FrontMatterValue? {
        guard case .map(let members) = self else { return nil }
        return members.last { $0.key == key }?.value
    }
}

extension FrontMatterValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
    /// Creates a string value.
    public init(stringLiteral value: String) { self = .string(value) }
    /// Creates a bool value.
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    /// Creates an int value.
    public init(integerLiteral value: Int) { self = .int(value) }
    /// Creates a double value.
    public init(floatLiteral value: Double) { self = .double(value) }
    /// Creates a list value.
    public init(arrayLiteral elements: FrontMatterValue...) { self = .list(elements) }
    /// Creates a map value that keeps the written order.
    public init(dictionaryLiteral elements: (String, FrontMatterValue)...) {
        self = .map(elements.map { Member(key: $0.0, value: $0.1) })
    }
    /// Creates a null value.
    public init(nilLiteral: ()) { self = .null }
}
