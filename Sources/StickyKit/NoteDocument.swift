/// A sticky.md note: Markdown with optional YAML front matter. Loading and saving without changes keeps every byte.
public struct NoteDocument: Sendable {
    /// A leading byte order mark, kept as it was and never part of the body.
    var bom: String
    /// The opening `---`, the front matter lines and the closing `---`; nil when the note has no front matter.
    var header: [TextLine]?
    /// Everything after the closing `---` line, or the whole file when there is no front matter.
    public internal(set) var body: String
    /// The front matter entries and typed fields; empty when the note has no front matter.
    public internal(set) var frontMatter: FrontMatter
    var bodyScan: BodyScan

    /// Reads a note from its text. Never fails: problems are listed in `parseErrors`.
    public init(contents: String) {
        var text = contents
        bom = ""
        if text.unicodeScalars.first == "\u{FEFF}" {
            bom = "\u{FEFF}"
            text.unicodeScalars.removeFirst()
        }
        let lines = TextLine.split(text)
        if let first = lines.first, Self.isDelimiter(first),
            let closing = lines.dropFirst().firstIndex(where: Self.isDelimiter)
        {
            header = Array(lines[...closing])
            body = lines[(closing + 1)...].map(\.raw).joined()
        } else {
            header = nil
            body = text
        }
        frontMatter = .empty
        bodyScan = BodyScan(body: body)
        refreshFrontMatter()
    }

    /// True when the file starts with a `---` line and has a later closing `---` line.
    public var hasFrontMatter: Bool { header != nil }

    /// The action lines of the body, outside code fences and result blocks.
    public var actions: [ActionLine] { bodyScan.actions }

    /// The result blocks of the body, outside code fences.
    public var resultBlocks: [ResultBlock] { bodyScan.resultBlocks }

    /// Everything that is wrong with the note, ordered by line. Empty for a valid note.
    public var parseErrors: [NoteParseError] {
        let bodyStart = header?.count ?? 0
        return frontMatter.errors
            + bodyScan.unclosedResultMarkers.map { .unclosedResultBlock(line: bodyStart + $0 + 1) }
    }

    /// The full text of the note, byte-identical to the input when nothing was changed.
    public func serialized() -> String {
        bom + (header ?? []).map(\.raw).joined() + body
    }

    /// Recomputes the front matter view from the header lines.
    mutating func refreshFrontMatter() {
        guard let header else {
            frontMatter = .empty
            return
        }
        frontMatter = FrontMatter(lines: header[1..<(header.count - 1)].map(\.text))
    }

    private static func isDelimiter(_ line: TextLine) -> Bool {
        let scalars = line.text.unicodeScalars
        return scalars.starts(with: "---".unicodeScalars) && scalars.dropFirst(3).allSatisfy(\.isInlineSpace)
    }
}
