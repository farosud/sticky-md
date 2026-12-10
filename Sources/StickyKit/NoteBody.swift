/// A body line that asks the AI or a named agent to do something.
public struct ActionLine: Sendable, Equatable {
    /// Who the action is for.
    public enum Kind: Sendable, Equatable {
        /// `@ai` or `/do`: the note's own or the default provider.
        case ai
        /// `@<name>`: an agent; whether the name is registered is for the caller to check.
        case agent(String)
    }

    /// The 0-based index of the line in the body.
    public let lineIndex: Int
    public let kind: Kind
    /// The text after the trigger, without surrounding spaces.
    public let instruction: String
    /// The result block that starts on the line right below, if there is one.
    public let result: ResultBlock?
}

/// An `<!-- ai:result ... -->` to `<!-- /ai:result -->` block in the body.
public struct ResultBlock: Sendable, Equatable {
    /// One `key=value` attribute of the opening marker.
    public struct Attribute: Sendable, Equatable {
        public let key: String
        public let value: String
    }

    /// The body lines of the block, from the opening marker to the closing marker.
    public let lines: ClosedRange<Int>
    /// The attributes of the opening marker, in file order.
    public let attributes: [Attribute]
    /// The raw text between the two markers.
    public let content: String

    /// The value of the first attribute named `key`.
    public subscript(key: String) -> String? {
        attributes.first { $0.key == key }?.value
    }
}

/// What a scan of the body found. Line numbers are body line indexes.
struct BodyScan: Sendable {
    var actions: [ActionLine] = []
    var resultBlocks: [ResultBlock] = []
    var unclosedResultMarkers: [Int] = []

    init(body: String) {
        let lines = TextLine.split(body)
        let texts = lines.map { Array($0.text.unicodeScalars) }
        var found: [(lineIndex: Int, kind: ActionLine.Kind, instruction: String)] = []
        var index = 0
        while index < texts.count {
            let text = texts[index]
            if let fence = Self.openingFence(text) {
                index += 1
                while index < texts.count, !Self.closesFence(texts[index], fence) { index += 1 }
                index += 1
            } else if let attributes = Self.resultOpening(text) {
                if let close = texts[(index + 1)...].firstIndex(where: Self.isResultClosing) {
                    let content = lines[(index + 1)..<close].map(\.raw).joined()
                    resultBlocks.append(ResultBlock(lines: index...close, attributes: attributes, content: content))
                    index = close + 1
                } else {
                    unclosedResultMarkers.append(index)
                    index += 1
                }
            } else {
                if let (kind, instruction) = Self.action(text) { found.append((index, kind, instruction)) }
                index += 1
            }
        }
        actions = found.map { action in
            let result = resultBlocks.first { $0.lines.lowerBound == action.lineIndex + 1 }
            return ActionLine(
                lineIndex: action.lineIndex, kind: action.kind, instruction: action.instruction, result: result)
        }
    }

    // MARK: Fences

    private struct Fence {
        let marker: Unicode.Scalar
        let length: Int
    }

    /// The fence run at the start of a line (after at most three spaces) and what follows it.
    private static func fenceRun(_ text: [Unicode.Scalar]) -> (fence: Fence, rest: ArraySlice<Unicode.Scalar>)? {
        let indent = text.firstIndex { $0 != " " } ?? text.count
        guard indent <= 3, indent < text.count, text[indent] == "`" || text[indent] == "~" else { return nil }
        let marker = text[indent]
        let end = text[indent...].firstIndex { $0 != marker } ?? text.count
        guard end - indent >= 3 else { return nil }
        return (Fence(marker: marker, length: end - indent), text[end...])
    }

    private static func openingFence(_ text: [Unicode.Scalar]) -> Fence? {
        guard let (fence, rest) = fenceRun(text) else { return nil }
        if fence.marker == "`", rest.contains("`") { return nil }
        return fence
    }

    private static func closesFence(_ text: [Unicode.Scalar], _ opening: Fence) -> Bool {
        guard let (fence, rest) = fenceRun(text) else { return false }
        return fence.marker == opening.marker && fence.length >= opening.length && rest.allSatisfy(\.isInlineSpace)
    }

    // MARK: Result markers

    /// The text inside `<!-- ... -->` when the whole line is one HTML comment.
    private static func commentText(_ text: [Unicode.Scalar]) -> [Unicode.Scalar]? {
        let line = text.trimmed
        guard line.count >= 7, line.starts(with: "<!--".unicodeScalars),
            line.suffix(3).elementsEqual("-->".unicodeScalars)
        else { return nil }
        return Array(line[4..<(line.count - 3)]).trimmed
    }

    private static func resultOpening(_ text: [Unicode.Scalar]) -> [ResultBlock.Attribute]? {
        let name = "ai:result".unicodeScalars
        guard let comment = commentText(text), comment.starts(with: name) else { return nil }
        let rest = comment[name.count...]
        guard rest.first.map(\.isInlineSpace) ?? true else { return nil }
        return attributes(rest)
    }

    private static func isResultClosing(_ text: [Unicode.Scalar]) -> Bool {
        commentText(text).map { $0.elementsEqual("/ai:result".unicodeScalars) } ?? false
    }

    /// Reads space-separated `key=value` pairs; a value with spaces is in double quotes (`\"` and `\\` escape).
    private static func attributes(_ text: ArraySlice<Unicode.Scalar>) -> [ResultBlock.Attribute] {
        var attributes: [ResultBlock.Attribute] = []
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isInlineSpace {
                index += 1
                continue
            }
            var key: [Unicode.Scalar] = []
            while index < text.endIndex, text[index] != "=", !text[index].isInlineSpace {
                key.append(text[index])
                index += 1
            }
            guard index < text.endIndex, text[index] == "=" else { continue }
            index += 1
            var value: [Unicode.Scalar] = []
            if index < text.endIndex, text[index] == "\"" {
                index += 1
                while index < text.endIndex, text[index] != "\"" {
                    if text[index] == "\\", index + 1 < text.endIndex,
                        text[index + 1] == "\"" || text[index + 1] == "\\"
                    {
                        index += 1
                    }
                    value.append(text[index])
                    index += 1
                }
                index += 1
            } else {
                while index < text.endIndex, !text[index].isInlineSpace {
                    value.append(text[index])
                    index += 1
                }
            }
            if !key.isEmpty { attributes.append(ResultBlock.Attribute(key: key.string, value: value.string)) }
        }
        return attributes
    }

    // MARK: Actions

    /// Reads `@ai ...`, `/do ...` or `@<name> ...` at the start of a line.
    private static func action(_ text: [Unicode.Scalar]) -> (ActionLine.Kind, String)? {
        let kind: ActionLine.Kind
        let rest: ArraySlice<Unicode.Scalar>
        if text.starts(with: "/do".unicodeScalars) {
            kind = .ai
            rest = text[3...]
        } else if text.first == "@" {
            let end = text[1...].firstIndex { !isNameScalar($0) } ?? text.count
            guard end > 1, text[1] != "-" else { return nil }
            let name = Array(text[1..<end]).string
            kind = name == "ai" ? .ai : .agent(name)
            rest = text[end...]
        } else {
            return nil
        }
        guard rest.first.map(\.isInlineSpace) ?? true else { return nil }
        return (kind, Array(rest).trimmed.string)
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
    }
}
