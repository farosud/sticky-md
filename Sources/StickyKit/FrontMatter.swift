/// A read-only view of a note's front matter: its entries in file order and typed access to the known fields.
public struct FrontMatter: Sendable {
    /// One top-level `key: value` entry.
    public struct Entry: Sendable {
        public let key: String
        /// The value, or nil when it could not be read (see `NoteParseError.unreadableValue`).
        public let value: FrontMatterValue?
        /// The 1-based file line of the key.
        public let line: Int
        /// The front matter lines this entry owns (0 is the line after the opening `---`).
        let lines: Range<Int>
        /// The text after `key:` on the key line.
        let inline: [Unicode.Scalar]
    }

    /// Every entry, in file order, duplicates included.
    public let entries: [Entry]
    let errors: [NoteParseError]

    static let empty = FrontMatter(entries: [], errors: [])

    private init(entries: [Entry], errors: [NoteParseError]) {
        self.entries = entries
        self.errors = errors
    }

    /// Reads the lines between the opening and the closing `---`.
    init(lines texts: [String]) {
        let lines = texts.map { Array($0.unicodeScalars) }
        var entries: [Entry] = []
        var errors: [NoteParseError] = []
        var seenKeys: Set<String> = []
        var index = 0
        while index < lines.count {
            let fileLine = index + 2
            guard YAMLReader.isContent(lines[index]) else {
                index += 1
                continue
            }
            guard let (key, rest) = YAMLReader.splitKey(lines[index][...]) else {
                errors.append(.malformedFrontMatterLine(line: fileLine))
                index += 1
                continue
            }
            let head = Array(YAMLReader.splitComment(rest).value).trimmed
            let isBlockScalar = head.first == "|" || head.first == ">"
            var end = index + 1
            var scan = index + 1
            while scan < lines.count {
                let line = lines[scan]
                let isIndented = line.first.map(\.isInlineSpace) ?? false
                if YAMLReader.isBlank(line) || (!YAMLReader.isContent(line) && !(isBlockScalar && isIndented)) {
                    scan += 1
                } else if isIndented || (head.isEmpty && YAMLReader.isSequenceItem(line[...])) {
                    scan += 1
                    end = scan
                } else {
                    break
                }
            }
            let value = try? YAMLReader.entryValue(inline: rest, continuation: lines[(index + 1)..<end])
            if value == nil { errors.append(.unreadableValue(key: key, line: fileLine)) }
            if !seenKeys.insert(key).inserted { errors.append(.duplicateKey(key: key, line: fileLine)) }
            entries.append(Entry(key: key, value: value, line: fileLine, lines: index..<end, inline: Array(rest)))
            index = end
        }
        self.entries = entries
        let all = (errors + Self.fieldErrors(in: entries)).enumerated()
        self.errors = all.sorted { (Self.line(of: $0.element), $0.offset) < (Self.line(of: $1.element), $1.offset) }
            .map(\.element)
    }

    // MARK: Generic access

    /// The keys in file order, without duplicates.
    public var keys: [String] {
        var seen: Set<String> = []
        return entries.map(\.key).filter { seen.insert($0).inserted }
    }

    /// The entry readers see for `key`: the last one when the key is duplicated.
    func entry(_ key: String) -> Entry? {
        entries.last { $0.key == key }
    }

    /// The value of `key`, or nil when the key is missing or its value is unreadable.
    public func value(_ key: String) -> FrontMatterValue? {
        entry(key)?.value
    }

    /// The value of `key` if it is a string.
    public func string(_ key: String) -> String? {
        value(key)?.stringValue
    }

    /// The value of `key` if it is a bool.
    public func bool(_ key: String) -> Bool? {
        value(key)?.boolValue
    }

    /// The value of `key` if it is a list that holds only strings.
    public func strings(_ key: String) -> [String]? {
        value(key)?.stringsValue
    }

    // MARK: Known fields

    /// `spec_version`: the spec version the note follows.
    public var specVersion: String? { string("spec_version") }
    /// `id`: the note's stable id.
    public var id: String? { string("id") }
    /// `title`.
    public var title: String? { string("title") }
    /// `color`: nil when missing or invalid (for example an unquoted hex color).
    public var color: NoteColor? { string("color").flatMap(NoteColor.init(text:)) }
    /// `pinned`.
    public var pinned: Bool? { bool("pinned") }
    /// `created`: the original timestamp text.
    public var created: String? { string("created") }
    /// `updated`: the original timestamp text.
    public var updated: String? { string("updated") }
    /// `remind_at`: the original timestamp text.
    public var remindAt: String? { string("remind_at") }
    /// `tags`.
    public var tags: [String]? { strings("tags") }
    /// `status`: nil when missing or not one of the known values.
    public var status: NoteStatus? { string("status").flatMap(NoteStatus.init(rawValue:)) }
    /// `type`: nil when missing; an unknown type reads as `.plain`.
    public var type: NoteType? { string("type").map { NoteType(rawValue: $0) ?? .plain } }
    /// `agent`: the registered agent this note belongs to.
    public var agent: String? { string("agent") }
    /// `ai`: the per-note provider and model override.
    public var ai: AIOverride? {
        guard let map = value("ai"), case .map = map else { return nil }
        return AIOverride(provider: map["provider"]?.stringValue, model: map["model"]?.stringValue)
    }
    /// `position`: a hint for where to place the note when it is first shown.
    public var position: PositionHint? {
        guard let map = value("position"), case .map = map else { return nil }
        return PositionHint(
            x: map["x"]?.numberValue, y: map["y"]?.numberValue, width: map["w"]?.numberValue,
            height: map["h"]?.numberValue, display: map["display"]?.stringValue)
    }
    /// `trashed_from`: the note's path before it was moved to the trash.
    public var trashedFrom: String? { string("trashed_from") }
    /// `trashed_at`: the original timestamp text.
    public var trashedAt: String? { string("trashed_at") }

    // MARK: Validation

    private static let stringFields: Set<String> = [
        "spec_version", "id", "title", "created", "updated", "remind_at", "status", "type", "agent", "trashed_from",
        "trashed_at",
    ]

    private static func fieldErrors(in entries: [Entry]) -> [NoteParseError] {
        var errors: [NoteParseError] = []
        var effective: [String: Entry] = [:]
        for entry in entries { effective[entry.key] = entry }
        for entry in effective.values {
            guard let value = entry.value, let problem = problem(key: entry.key, value: value, inline: entry.inline)
            else { continue }
            errors.append(.invalidField(key: entry.key, line: entry.line, problem: problem))
        }
        return errors
    }

    private static func problem(key: String, value: FrontMatterValue, inline: [Unicode.Scalar]) -> FieldProblem? {
        if key == "color" {
            switch value {
            case .string(let text): return NoteColor(text: text) == nil ? .invalidColor : nil
            case .null:
                return isHexColor(Array(YAMLReader.splitComment(inline[...]).comment).trimmed) ? .unquotedHexColor : nil
            default: return .expectedString
            }
        }
        if value == .null { return nil }
        switch key {
        case "status":
            guard let text = value.stringValue else { return .expectedString }
            return NoteStatus(rawValue: text) == nil ? .unknownStatus : nil
        case "pinned": return value.boolValue == nil ? .expectedBool : nil
        case "tags": return value.stringsValue == nil ? .expectedStringList : nil
        case "ai", "position":
            if case .map = value { return nil }
            return .expectedMap
        default: return stringFields.contains(key) && value.stringValue == nil ? .expectedString : nil
        }
    }

    /// True for `#` followed by 3, 4, 6 or 8 hex digits and nothing else.
    static func isHexColor(_ text: [Unicode.Scalar]) -> Bool {
        guard text.first == "#", [4, 5, 7, 9].contains(text.count) else { return false }
        return text.dropFirst().allSatisfy { $0.properties.isASCIIHexDigit }
    }

    private static func line(of error: NoteParseError) -> Int {
        switch error {
        case .malformedFrontMatterLine(let line), .duplicateKey(_, let line), .unreadableValue(_, let line),
            .invalidField(_, let line, _), .unclosedResultBlock(let line):
            return line
        }
    }
}

/// A note color: a named color or a `#RRGGBB` hex color.
public enum NoteColor: Sendable, Equatable {
    case named(String)
    case hex(String)

    /// Reads a color value; nil when it is empty, or starts with `#` but is not `#RRGGBB`.
    public init?(text: String) {
        let scalars = Array(text.unicodeScalars)
        if scalars.first == "#" {
            guard scalars.count == 7, FrontMatter.isHexColor(scalars) else { return nil }
            self = .hex(text)
        } else {
            guard !scalars.trimmed.isEmpty else { return nil }
            self = .named(text)
        }
    }

    /// The text to store in the front matter.
    public var text: String {
        switch self {
        case .named(let name): return name
        case .hex(let hex): return hex
        }
    }
}

/// The `status` field.
public enum NoteStatus: String, Sendable, Equatable {
    case open
    case done
    case archived
}

/// The `type` field.
public enum NoteType: String, Sendable, Equatable {
    case plain
    case checklist
    case agent
}

/// The `ai` field: a provider name from the folder config and a model id.
public struct AIOverride: Sendable, Equatable {
    public let provider: String?
    public let model: String?

    /// Creates an override; nil means "use the folder default".
    public init(provider: String?, model: String?) {
        self.provider = provider
        self.model = model
    }
}

/// The `position` field: a creation hint in logical pixels, not live window geometry.
public struct PositionHint: Sendable, Equatable {
    public let x: Double?
    public let y: Double?
    public let width: Double?
    public let height: Double?
    public let display: String?

    /// Creates a position hint.
    public init(x: Double?, y: Double?, width: Double?, height: Double?, display: String?) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.display = display
    }
}
