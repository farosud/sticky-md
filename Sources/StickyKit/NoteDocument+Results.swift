import Foundation

/// The state of an action, stored in its result marker.
public enum ActionStatus: String, Sendable, Equatable {
    case pending, done, failed
}

/// Who ran an action: a provider (`@ai`, `/do`) or a named agent.
public enum ActionRunner: Sendable, Equatable {
    case provider(String)
    case agent(String)
}

/// The result block a writer wants under an action line.
public struct ActionResult: Sendable, Equatable {
    /// The stable action id: `[A-Za-z0-9_-]`, 1 to 64 characters, unique in the note.
    public var id: String
    public var status: ActionStatus
    public var runner: ActionRunner
    /// The model id, when known.
    public var model: String?
    /// The time of this status change, ISO 8601 with an offset.
    public var at: String
    /// A short reason; only with `.failed`. Line breaks and `-->` are made safe when it is written.
    public var error: String?
    /// The text between the markers. `-->` is written as `--&gt;`.
    public var content: String

    /// Creates a result.
    public init(
        id: String, status: ActionStatus, runner: ActionRunner, model: String? = nil, at: String,
        error: String? = nil, content: String = ""
    ) {
        self.id = id
        self.status = status
        self.runner = runner
        self.model = model
        self.at = at
        self.error = error
        self.content = content
    }
}

/// Why a result block could not be written. The note is left as it was.
public enum ResultBlockError: Error, Sendable, Equatable {
    /// An attribute of the result does not fit the marker grammar (`id`, `provider`, `agent`, `model`, `at`), or
    /// `error` is set on a result that did not fail.
    case invalidAttribute(key: String)
    /// The body line is not an action line (it may be inside a code fence or a result block).
    case notAnActionLine(Int)
    /// The action line already has a result block; replace that block by its id instead.
    case actionHasResult(line: Int)
    /// The note already has a result block with this id.
    case duplicateID(String)
    /// The note has no result block with this id.
    case unknownID(String)
    /// The block is `done` or `failed`: only a `pending` block can be finished.
    case notPending(id: String)
}

extension ResultBlock {
    /// The `id` attribute.
    public var id: String? { self["id"] }

    /// The `status` attribute, nil when it is missing or not a known status.
    public var status: ActionStatus? { self["status"].flatMap(ActionStatus.init(rawValue:)) }

    /// The content as the user should see it: `--&gt;` shown as `-->`.
    public var displayContent: String { content.replacingOccurrences(of: "--&gt;", with: "-->") }
}

extension NoteDocument {
    /// The result block with this action id.
    public func resultBlock(id: String) -> ResultBlock? {
        resultBlocks.first { $0.id == id }
    }

    /// Writes a new result block on the lines right below the action line at `lineIndex` (a body line index).
    ///
    /// Only lines are added; every existing line keeps its bytes. One exception: an action on the last line of a
    /// file with no final newline gets a line ending, and the closing marker is then written without one.
    public mutating func insertResult(_ result: ActionResult, belowActionAt lineIndex: Int) throws {
        try result.validate()
        guard let action = actions.first(where: { $0.lineIndex == lineIndex }) else {
            throw ResultBlockError.notAnActionLine(lineIndex)
        }
        guard action.result == nil else { throw ResultBlockError.actionHasResult(line: lineIndex) }
        guard resultBlock(id: result.id) == nil else { throw ResultBlockError.duplicateID(result.id) }

        var lines = TextLine.split(body)
        var lastTerminator = lines[lineIndex].terminator
        let newline = lastTerminator.isEmpty ? defaultNewline(lines) : lastTerminator
        if lastTerminator.isEmpty {
            lines[lineIndex].terminator = newline
        } else {
            lastTerminator = newline
        }
        var block = ([result.marker(keeping: [])] + result.contentLines).map {
            TextLine(text: $0, terminator: newline)
        }
        block.append(TextLine(text: ActionResult.closingMarker, terminator: lastTerminator))
        lines.insert(contentsOf: block, at: lineIndex + 1)
        setBody(lines.map(\.raw).joined())
    }

    /// Replaces the result block that has `result.id`, wherever it is in the body. Only the block's lines change.
    ///
    /// A `.pending` result may replace a block in any state (a re-run keeps the id); a `.done` or `.failed` result
    /// may only replace a `.pending` block. Attributes of the old marker that StickyKit does not know are kept.
    public mutating func replaceResult(_ result: ActionResult) throws {
        try result.validate()
        let matches = resultBlocks.filter { $0.id == result.id }
        guard let block = matches.first else { throw ResultBlockError.unknownID(result.id) }
        guard matches.count == 1 else { throw ResultBlockError.duplicateID(result.id) }
        guard result.status == .pending || block.status == .pending else {
            throw ResultBlockError.notPending(id: result.id)
        }

        var lines = TextLine.split(body)
        let newline = lines[block.lines.lowerBound].terminator
        let unknown = block.attributes.filter { !ActionResult.knownKeys.contains($0.key) }
        var replacement = ([result.marker(keeping: unknown)] + result.contentLines).map {
            TextLine(text: $0, terminator: newline)
        }
        replacement.append(lines[block.lines.upperBound])
        lines.replaceSubrange(block.lines, with: replacement)
        setBody(lines.map(\.raw).joined())
    }

    /// The line ending new lines get when the line they follow has none: the note's own, or LF.
    private func defaultNewline(_ bodyLines: [TextLine]) -> String {
        let terminators = bodyLines.map(\.terminator) + (header ?? []).map(\.terminator)
        return terminators.first { !$0.isEmpty } ?? "\n"
    }
}

extension ActionResult {
    static let closingMarker = "<!-- /ai:result -->"
    static let knownKeys: Set<String> = ["id", "status", "provider", "agent", "model", "at", "error"]

    /// The longest `error` value that is written.
    static let maxErrorLength = 200

    /// Checks the attributes against the marker grammar of spec 3.2.
    func validate() throws {
        guard id.wholeMatch(of: #/[A-Za-z0-9_-]{1,64}/#) != nil else {
            throw ResultBlockError.invalidAttribute(key: "id")
        }
        switch runner {
        case .provider(let name):
            guard Self.isName(name) else { throw ResultBlockError.invalidAttribute(key: "provider") }
        case .agent(let name):
            guard Self.isName(name) else { throw ResultBlockError.invalidAttribute(key: "agent") }
        }
        if let model {
            let isSafe = !model.isEmpty && !model.contains("-->") && !model.unicodeScalars.contains(where: Self.isBreak)
            guard isSafe else { throw ResultBlockError.invalidAttribute(key: "model") }
        }
        let timestamp = #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})/#
        guard at.wholeMatch(of: timestamp) != nil else { throw ResultBlockError.invalidAttribute(key: "at") }
        guard error == nil || status == .failed else { throw ResultBlockError.invalidAttribute(key: "error") }
    }

    /// The opening marker line, with the attributes of an older marker that are not StickyKit's own at the end.
    func marker(keeping unknown: [ResultBlock.Attribute]) -> String {
        var attributes: [(String, String)] = [("id", id), ("status", status.rawValue)]
        switch runner {
        case .provider(let name): attributes.append(("provider", name))
        case .agent(let name): attributes.append(("agent", name))
        }
        if let model { attributes.append(("model", model)) }
        attributes.append(("at", at))
        if let error { attributes.append(("error", Self.safeError(error))) }
        attributes += unknown.map { ($0.key, $0.value) }
        let pairs = attributes.map { "\($0.0)=\(Self.encoded($0.1))" }
        return "<!-- ai:result " + pairs.joined(separator: " ") + " -->"
    }

    /// The content as lines without terminators, with every `-->` written as `--&gt;`.
    var contentLines: [String] {
        let escaped = content.replacingOccurrences(of: "-->", with: "--&gt;")
        let unified = escaped.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return TextLine.split(unified).map(\.text)
    }

    /// An error reason on one line, with no `-->`, at most `maxErrorLength` characters, never empty.
    static func safeError(_ error: String) -> String {
        let words = error.unicodeScalars.split(whereSeparator: { isBreak($0) || $0.isInlineSpace })
        let line = words.map { String($0) }.joined(separator: " ").replacingOccurrences(of: "-->", with: "--&gt;")
        return line.isEmpty ? "unknown" : String(line.prefix(maxErrorLength))
    }

    /// A marker value: bare when it has no space or quote, else in double quotes with `\"` and `\\`.
    private static func encoded(_ value: String) -> String {
        let needsQuotes = value.isEmpty || value.unicodeScalars.contains { $0.isInlineSpace || $0 == "\"" }
        guard needsQuotes else { return value }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }

    private static func isName(_ name: String) -> Bool {
        name.wholeMatch(of: #/[a-z0-9][a-z0-9-]*/#) != nil
    }

    /// True for a line break or another control character, none of which fit on a marker line.
    private static func isBreak(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value < 0x20 && scalar != "\t") || scalar.value == 0x7F || scalar == "\u{85}" || scalar == "\u{2028}"
            || scalar == "\u{2029}"
    }
}
