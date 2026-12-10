/// Thrown inside the reader when a value is not valid YAML or is outside the subset StickyKit reads.
struct YAMLReadError: Error {}

/// Reads the YAML subset that note front matter uses. Read-only: nothing here ever produces file text.
enum YAMLReader {
    typealias Scalars = [Unicode.Scalar]

    // MARK: Lines

    /// True for a line that has something other than whitespace or a comment.
    static func isContent(_ line: Scalars) -> Bool {
        guard let first = line.first(where: { !$0.isInlineSpace }) else { return false }
        return first != "#"
    }

    static func isBlank(_ line: Scalars) -> Bool {
        line.allSatisfy(\.isInlineSpace)
    }

    /// The number of leading spaces. Tabs do not count: YAML does not allow them as indentation.
    static func indent(_ line: Scalars) -> Int {
        line.firstIndex { $0 != " " } ?? line.count
    }

    static func isSequenceItem(_ text: ArraySlice<Unicode.Scalar>) -> Bool {
        guard text.first == "-" else { return false }
        return text.count == 1 || text[text.startIndex + 1].isInlineSpace
    }

    /// Splits a `key: rest` line. Returns nil when the line does not start with a mapping key.
    static func splitKey(_ line: ArraySlice<Unicode.Scalar>) -> (key: String, rest: ArraySlice<Unicode.Scalar>)? {
        guard let first = line.first, !first.isInlineSpace else { return nil }
        if first == "\"" || first == "'" {
            var scanner = FlowScanner(Array(line))
            guard let key = try? scanner.quoted() else { return nil }
            scanner.skipInlineSpace()
            guard scanner.peek == ":" else { return nil }
            scanner.position += 1
            guard scanner.peek.map(\.isInlineSpace) ?? true else { return nil }
            return (key, line.dropFirst(scanner.position))
        }
        let second = line.dropFirst().first
        if "[]{},#&*!|>%@`".unicodeScalars.contains(first) { return nil }
        if "-?:".unicodeScalars.contains(first), second.map(\.isInlineSpace) ?? true { return nil }
        var index = line.startIndex
        while index < line.endIndex {
            let scalar = line[index]
            if scalar == "#", line[index - 1].isInlineSpace { return nil }
            if scalar == ":" {
                let next = index + 1
                if next == line.endIndex || line[next].isInlineSpace {
                    let key = Array(line[line.startIndex..<index]).trimmed
                    return key.isEmpty ? nil : (key.string, line[next...])
                }
            }
            index += 1
        }
        return nil
    }

    /// Splits the text after `key:` into the value and a trailing comment (with the spaces before its `#`).
    static func splitComment(
        _ rest: ArraySlice<Unicode.Scalar>
    ) -> (value: ArraySlice<Unicode.Scalar>, comment: ArraySlice<Unicode.Scalar>) {
        var index = rest.startIndex
        var quoteMayOpen = true
        while index < rest.endIndex {
            let scalar = rest[index]
            if quoteMayOpen, scalar == "\"" || scalar == "'" {
                index += 1
                while index < rest.endIndex {
                    if scalar == "\"", rest[index] == "\\" {
                        index += 2
                    } else if rest[index] == scalar {
                        index += 1
                        if scalar == "'", index < rest.endIndex, rest[index] == "'" {
                            index += 1
                        } else {
                            break
                        }
                    } else {
                        index += 1
                    }
                }
                index = min(index, rest.endIndex)
                quoteMayOpen = false
                continue
            }
            if scalar == "#", index == rest.startIndex || rest[index - 1].isInlineSpace {
                var start = index
                while start > rest.startIndex, rest[start - 1].isInlineSpace { start -= 1 }
                return (rest[rest.startIndex..<start], rest[start...])
            }
            quoteMayOpen = scalar.isInlineSpace || "[{,:".unicodeScalars.contains(scalar)
            index += 1
        }
        return (rest, rest[rest.endIndex...])
    }

    // MARK: Values

    /// Reads the value of a mapping entry from the text after `key:` and the lines that continue it.
    static func entryValue(
        inline: ArraySlice<Unicode.Scalar>, continuation: ArraySlice<Scalars>
    ) throws -> FrontMatterValue {
        let head = Array(splitComment(inline).value).trimmed
        if head.isEmpty { return try collection(Array(continuation)) }
        if head[0] == "|" || head[0] == ">" {
            return .string(try blockScalar(header: head, lines: continuation))
        }
        var text = Array(inline)
        for line in continuation {
            text.append("\n")
            text.append(contentsOf: line)
        }
        return try flowDocument(text)
    }

    private static func flowDocument(_ text: Scalars) throws -> FrontMatterValue {
        var scanner = FlowScanner(text)
        let value = try scanner.node(inFlow: false)
        scanner.skipTrivia()
        guard scanner.atEnd else { throw YAMLReadError() }
        return value
    }

    /// Reads an indented block: a sequence, a mapping, or a scalar or flow value placed on its own lines.
    private static func collection(_ lines: [Scalars]) throws -> FrontMatterValue {
        guard let first = lines.firstIndex(where: isContent) else { return .null }
        let depth = indent(lines[first])
        let text = lines[first][depth...]
        if isSequenceItem(text) { return try sequence(lines, from: first, indent: depth) }
        if splitKey(text) != nil { return try mapping(lines, from: first, indent: depth) }
        var joined: Scalars = []
        for line in lines[first...] {
            joined.append(contentsOf: line)
            joined.append("\n")
        }
        return try flowDocument(joined)
    }

    private static func sequence(_ lines: [Scalars], from first: Int, indent depth: Int) throws -> FrontMatterValue {
        var items: [FrontMatterValue] = []
        var index = first
        while index < lines.count {
            guard isContent(lines[index]) else {
                index += 1
                continue
            }
            guard indent(lines[index]) == depth, isSequenceItem(lines[index][depth...]) else {
                throw YAMLReadError()
            }
            var end = index + 1
            while end < lines.count, !isContent(lines[end]) || indent(lines[end]) > depth { end += 1 }
            let afterDash = lines[index][(depth + 1)...]
            let inline = afterDash.drop(while: \.isInlineSpace)
            if splitKey(inline) != nil {
                let padding = Scalars(repeating: " ", count: inline.startIndex)
                let nested = [padding + inline] + lines[(index + 1)..<end]
                items.append(try collection(nested))
            } else {
                items.append(try entryValue(inline: afterDash, continuation: lines[(index + 1)..<end]))
            }
            index = end
        }
        return .list(items)
    }

    private static func mapping(_ lines: [Scalars], from first: Int, indent depth: Int) throws -> FrontMatterValue {
        var members: [FrontMatterValue.Member] = []
        var index = first
        while index < lines.count {
            guard isContent(lines[index]) else {
                index += 1
                continue
            }
            guard indent(lines[index]) == depth, let (key, rest) = splitKey(lines[index][depth...]) else {
                throw YAMLReadError()
            }
            let hasInlineValue = !Array(splitComment(rest).value).trimmed.isEmpty
            var end = index + 1
            while end < lines.count {
                if isContent(lines[end]) {
                    let lineIndent = indent(lines[end])
                    let isChildSequence =
                        !hasInlineValue && lineIndent == depth && isSequenceItem(lines[end][depth...])
                    guard lineIndent > depth || isChildSequence else { break }
                }
                end += 1
            }
            let value = try entryValue(inline: rest, continuation: lines[(index + 1)..<end])
            members.append(FrontMatterValue.Member(key: key, value: value))
            index = end
        }
        return .map(members)
    }

    private static func blockScalar(header: Scalars, lines: ArraySlice<Scalars>) throws -> String {
        let isFolded = header[0] == ">"
        var chomping: Unicode.Scalar?
        for scalar in header.dropFirst() {
            guard scalar == "+" || scalar == "-", chomping == nil else { throw YAMLReadError() }
            chomping = scalar
        }
        guard let firstText = lines.first(where: { !isBlank($0) }) else { return "" }
        let depth = indent(firstText)
        var content: [String] = []
        for line in lines {
            if isBlank(line) {
                content.append("")
            } else {
                guard indent(line) >= depth else { throw YAMLReadError() }
                content.append(Array(line[depth...]).string)
            }
        }
        var trailingBlankLines = 0
        while content.last == "" {
            content.removeLast()
            trailingBlankLines += 1
        }
        let text = isFolded ? fold(content) : content.joined(separator: "\n")
        switch chomping {
        case "-": return text
        case "+": return text + String(repeating: "\n", count: trailingBlankLines + 1)
        default: return text.isEmpty ? "" : text + "\n"
        }
    }

    /// Folds the lines of a `>` scalar: single line breaks become spaces, blank and indented lines keep theirs.
    private static func fold(_ lines: [String]) -> String {
        enum Previous { case none, text, blank, indented }
        var result = ""
        var previous = Previous.none
        for line in lines {
            if line.isEmpty {
                result += "\n"
                previous = .blank
            } else if line.unicodeScalars.first.map(\.isInlineSpace) ?? false {
                if previous == .text || previous == .indented { result += "\n" }
                result += line
                previous = .indented
            } else {
                if previous == .text { result += " " }
                if previous == .indented { result += "\n" }
                result += line
                previous = .text
            }
        }
        return result
    }

    /// Resolves a plain scalar with the YAML 1.2 core schema.
    static func resolve(_ text: String) -> FrontMatterValue {
        switch text {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE": return .bool(true)
        case "false", "False", "FALSE": return .bool(false)
        case ".inf", ".Inf", ".INF", "+.inf", "+.Inf", "+.INF": return .double(.infinity)
        case "-.inf", "-.Inf", "-.INF": return .double(-.infinity)
        case ".nan", ".NaN", ".NAN": return .double(.nan)
        default: break
        }
        return number(Array(text.unicodeScalars), text) ?? .string(text)
    }

    /// Reads `12`, `-3`, `0o17`, `0x1F`, `1.5`, `.5`, `1e3`; nil for anything else.
    private static func number(_ scalars: Scalars, _ text: String) -> FrontMatterValue? {
        func isDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }
        if scalars.count > 2, scalars[0] == "0", scalars[1] == "o" || scalars[1] == "x" {
            guard scalars[2...].allSatisfy(\.properties.isASCIIHexDigit) else { return nil }
            return Int(String(text.dropFirst(2)), radix: scalars[1] == "o" ? 8 : 16).map { .int($0) }
        }
        var index = 0
        func skipDigits() -> Int {
            let start = index
            while index < scalars.count, isDigit(scalars[index]) { index += 1 }
            return index - start
        }
        if index < scalars.count, scalars[index] == "-" || scalars[index] == "+" { index += 1 }
        let integerDigits = skipDigits()
        if index == scalars.count {
            guard integerDigits > 0 else { return nil }
            return Int(text).map { .int($0) } ?? Double(text).map { .double($0) }
        }
        var fractionDigits = 0
        if scalars[index] == "." {
            index += 1
            fractionDigits = skipDigits()
        }
        guard integerDigits + fractionDigits > 0 else { return nil }
        if index < scalars.count, scalars[index] == "e" || scalars[index] == "E" {
            index += 1
            if index < scalars.count, scalars[index] == "-" || scalars[index] == "+" { index += 1 }
            guard skipDigits() > 0 else { return nil }
        }
        guard index == scalars.count else { return nil }
        return Double(text).map { .double($0) }
    }
}

/// Scans scalars and flow collections. Line breaks in the text are `"\n"`.
struct FlowScanner {
    let text: [Unicode.Scalar]
    var position = 0

    init(_ text: [Unicode.Scalar]) {
        self.text = text
    }

    var atEnd: Bool { position >= text.count }
    var peek: Unicode.Scalar? { position < text.count ? text[position] : nil }
    private var next: Unicode.Scalar? { position + 1 < text.count ? text[position + 1] : nil }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isInlineSpace || scalar == "\n"
    }

    mutating func skipInlineSpace() {
        while let scalar = peek, scalar.isInlineSpace { position += 1 }
    }

    /// Skips whitespace, line breaks and comments.
    mutating func skipTrivia() {
        while let scalar = peek {
            if Self.isSpace(scalar) {
                position += 1
            } else if scalar == "#", position == 0 || Self.isSpace(text[position - 1]) {
                while let inComment = peek, inComment != "\n" { position += 1 }
            } else {
                break
            }
        }
    }

    mutating func node(inFlow: Bool) throws -> FrontMatterValue {
        skipTrivia()
        guard let scalar = peek else { throw YAMLReadError() }
        switch scalar {
        case "[": return try flowList()
        case "{": return try flowMap()
        case "\"", "'": return .string(try quoted())
        case "&", "*", "!", "|", ">", "%", "@", "`": throw YAMLReadError()
        default:
            if inFlow { return YAMLReader.resolve(try plainInFlow()) }
            if scalar == "-" || scalar == "?", next.map(Self.isSpace) ?? true { throw YAMLReadError() }
            return try plainInBlock()
        }
    }

    /// Reads a quoted scalar starting at the opening quote.
    mutating func quoted() throws -> String {
        guard let quote = peek, quote == "\"" || quote == "'" else { throw YAMLReadError() }
        position += 1
        var result = String.UnicodeScalarView()
        while let scalar = peek {
            position += 1
            if scalar == quote {
                if quote == "'", peek == "'" {
                    position += 1
                    result.append("'")
                    continue
                }
                return String(result)
            }
            if scalar == "\\", quote == "\"" {
                try escape(into: &result)
            } else if scalar == "\n" {
                while let last = result.last, last.isInlineSpace { result.removeLast() }
                var breaks = 1
                while let following = peek, Self.isSpace(following) {
                    if following == "\n" { breaks += 1 }
                    position += 1
                }
                let folded = breaks == 1 ? " " : String(repeating: "\n", count: breaks - 1)
                result.append(contentsOf: folded.unicodeScalars)
            } else {
                result.append(scalar)
            }
        }
        throw YAMLReadError()
    }

    private mutating func escape(into result: inout String.UnicodeScalarView) throws {
        guard let code = peek else { throw YAMLReadError() }
        position += 1
        switch code {
        case "0": result.append("\0")
        case "a": result.append("\u{07}")
        case "b": result.append("\u{08}")
        case "t", "\t": result.append("\t")
        case "n": result.append("\n")
        case "v": result.append("\u{0B}")
        case "f": result.append("\u{0C}")
        case "r": result.append("\r")
        case "e": result.append("\u{1B}")
        case " ", "\"", "/", "\\": result.append(code)
        case "N": result.append("\u{85}")
        case "_": result.append("\u{A0}")
        case "L": result.append("\u{2028}")
        case "P": result.append("\u{2029}")
        case "x": result.append(try hexEscape(digits: 2))
        case "u": result.append(try hexEscape(digits: 4))
        case "U": result.append(try hexEscape(digits: 8))
        case "\n": while let following = peek, following.isInlineSpace { position += 1 }
        default: throw YAMLReadError()
        }
    }

    private mutating func hexEscape(digits: Int) throws -> Unicode.Scalar {
        guard position + digits <= text.count else { throw YAMLReadError() }
        let hex = Array(text[position..<(position + digits)]).string
        position += digits
        guard let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else { throw YAMLReadError() }
        return scalar
    }

    /// Reads a plain scalar that runs to the end of the text; more than one line folds into one string.
    private mutating func plainInBlock() throws -> FrontMatterValue {
        var parts: [String] = []
        while !atEnd {
            var line: [Unicode.Scalar] = []
            while let scalar = peek, scalar != "\n" {
                if scalar == "#", line.last.map(\.isInlineSpace) ?? true {
                    while let inComment = peek, inComment != "\n" { position += 1 }
                    break
                }
                if scalar == ":", next.map(Self.isSpace) ?? true { throw YAMLReadError() }
                line.append(scalar)
                position += 1
            }
            position += 1
            let trimmed = line.trimmed
            if !trimmed.isEmpty { parts.append(trimmed.string) }
        }
        return parts.count == 1 ? YAMLReader.resolve(parts[0]) : .string(parts.joined(separator: " "))
    }

    private mutating func plainInFlow() throws -> String {
        var result: [Unicode.Scalar] = []
        while let scalar = peek {
            if ",]}\n".unicodeScalars.contains(scalar) { break }
            if scalar == "[" || scalar == "{" { throw YAMLReadError() }
            if scalar == ":", next.map({ Self.isSpace($0) || ",]}".unicodeScalars.contains($0) }) ?? true { break }
            if scalar == "#", result.last.map(\.isInlineSpace) ?? false { break }
            result.append(scalar)
            position += 1
        }
        let trimmed = result.trimmed
        guard !trimmed.isEmpty else { throw YAMLReadError() }
        return trimmed.string
    }

    private mutating func flowList() throws -> FrontMatterValue {
        position += 1
        var items: [FrontMatterValue] = []
        while true {
            skipTrivia()
            if peek == "]" { break }
            items.append(try node(inFlow: true))
            skipTrivia()
            if peek == "," {
                position += 1
            } else if peek != "]" {
                throw YAMLReadError()
            }
        }
        position += 1
        return .list(items)
    }

    private mutating func flowMap() throws -> FrontMatterValue {
        position += 1
        var members: [FrontMatterValue.Member] = []
        while true {
            skipTrivia()
            if peek == "}" { break }
            let key: String
            if peek == "\"" || peek == "'" {
                key = try quoted()
            } else {
                key = try plainInFlow()
            }
            skipTrivia()
            var value = FrontMatterValue.null
            if peek == ":" {
                position += 1
                skipTrivia()
                if peek != ",", peek != "}" { value = try node(inFlow: true) }
            }
            members.append(FrontMatterValue.Member(key: key, value: value))
            skipTrivia()
            if peek == "," {
                position += 1
            } else if peek != "}" {
                throw YAMLReadError()
            }
        }
        position += 1
        return .map(members)
    }
}
