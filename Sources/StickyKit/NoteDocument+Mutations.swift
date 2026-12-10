extension NoteDocument {
    /// Sets a front matter key by replacing only that key's lines, or inserting one before the closing `---`.
    ///
    /// Creates the front matter when the note has none. Every other line keeps its bytes.
    public mutating func set(_ key: String, to value: FrontMatterValue) {
        let texts = FrontMatterEncoder.lines(key: key, value: value)
        defer { refreshFrontMatter() }
        guard var lines = header else {
            let bodyTerminator = TextLine.split(body).first?.terminator ?? ""
            let newline = bodyTerminator.isEmpty ? "\n" : bodyTerminator
            let delimiter = TextLine(text: "---", terminator: newline)
            header = [delimiter] + texts.map { TextLine(text: $0, terminator: newline) } + [delimiter]
            return
        }
        var newLines = texts.map { TextLine(text: $0, terminator: lines[0].terminator) }
        if let entry = frontMatter.entry(key) {
            let range = (entry.lines.lowerBound + 1)..<(entry.lines.upperBound + 1)
            newLines[newLines.count - 1].terminator = lines[range.upperBound - 1].terminator
            if range.count == 1 { newLines[0].text += Self.keptComment(of: entry) }
            lines.replaceSubrange(range, with: newLines)
        } else {
            lines.insert(contentsOf: newLines, at: lines.count - 1)
        }
        header = lines
    }

    /// Removes every front matter entry with this key, and nothing else.
    public mutating func remove(_ key: String) {
        guard var lines = header else { return }
        for entry in frontMatter.entries.reversed() where entry.key == key {
            lines.removeSubrange((entry.lines.lowerBound + 1)..<(entry.lines.upperBound + 1))
        }
        header = lines
        refreshFrontMatter()
    }

    /// Replaces the body (everything after the closing `---`) and leaves the front matter lines untouched.
    ///
    /// If the file ended right at the closing `---` with no newline, that line gets one so the body starts on its
    /// own line.
    public mutating func setBody(_ newBody: String) {
        if var lines = header, lines[lines.count - 1].terminator.isEmpty, !newBody.isEmpty {
            lines[lines.count - 1].terminator = lines[0].terminator
            header = lines
        }
        body = newBody
        bodyScan = BodyScan(body: newBody)
    }

    /// The trailing `# comment` of a one-line entry, kept when its value is replaced.
    ///
    /// A lone hex color (`color: #FFEB3B`) is a value the author forgot to quote, not a comment worth keeping.
    private static func keptComment(of entry: FrontMatter.Entry) -> String {
        let (value, comment) = YAMLReader.splitComment(entry.inline[...])
        if Array(value).trimmed.isEmpty, FrontMatter.isHexColor(Array(comment).trimmed) { return "" }
        return Array(comment).string
    }
}
