/// One line of a file: its text and the exact terminator that followed it.
struct TextLine: Sendable, Equatable {
    var text: String
    /// `"\n"`, `"\r\n"`, or `""` for a last line with no final newline.
    var terminator: String

    var raw: String { text + terminator }

    /// Splits on LF and CRLF, keeping each terminator, so joining every `raw` gives the input back.
    static func split(_ string: String) -> [TextLine] {
        var lines: [TextLine] = []
        let scalars = string.unicodeScalars
        var start = scalars.startIndex
        var index = start
        while index < scalars.endIndex {
            if scalars[index] == "\n" {
                var textEnd = index
                var terminator = "\n"
                if textEnd > start {
                    let before = scalars.index(before: textEnd)
                    if scalars[before] == "\r" {
                        textEnd = before
                        terminator = "\r\n"
                    }
                }
                lines.append(TextLine(text: String(scalars[start..<textEnd]), terminator: terminator))
                start = scalars.index(after: index)
            }
            index = scalars.index(after: index)
        }
        if start < scalars.endIndex {
            lines.append(TextLine(text: String(scalars[start...]), terminator: ""))
        }
        return lines
    }
}

extension Unicode.Scalar {
    var isInlineSpace: Bool { self == " " || self == "\t" }
}

extension Array where Element == Unicode.Scalar {
    /// The scalars as a string.
    var string: String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: self)
        return String(view)
    }

    /// The scalars without leading and trailing spaces and tabs.
    var trimmed: [Unicode.Scalar] {
        var slice = self[...]
        while let first = slice.first, first.isInlineSpace { slice.removeFirst() }
        while let last = slice.last, last.isInlineSpace { slice.removeLast() }
        return Array(slice)
    }
}
