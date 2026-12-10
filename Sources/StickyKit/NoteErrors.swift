import Foundation

/// A problem found while reading a note. The note still loads and keeps every byte.
public enum NoteParseError: Error, Equatable, Sendable {
    /// A front matter line that is not a `key: value` line, a continuation of one, a comment or blank.
    case malformedFrontMatterLine(line: Int)
    /// A key that already appeared earlier in the front matter; readers see the last one.
    case duplicateKey(key: String, line: Int)
    /// A value that is not valid YAML, or uses YAML that StickyKit does not read (anchors, tags, complex keys).
    case unreadableValue(key: String, line: Int)
    /// A known field whose value has the wrong type or form.
    case invalidField(key: String, line: Int, problem: FieldProblem)
    /// An `<!-- ai:result ... -->` marker with no closing `<!-- /ai:result -->`; it is treated as plain text.
    case unclosedResultBlock(line: Int)
}

/// Why a known front matter field was rejected.
public enum FieldProblem: Error, Equatable, Sendable {
    case expectedString
    case expectedBool
    case expectedStringList
    case expectedMap
    /// `color: #FFEB3B` without quotes: YAML reads it as a comment, so the color is empty.
    case unquotedHexColor
    /// A color that is empty, or starts with `#` but is not `#RRGGBB`.
    case invalidColor
    /// A `status` other than `open`, `done` or `archived`.
    case unknownStatus
}

/// A failure reading or writing a note file.
public enum NoteFileError: Error, Sendable {
    case readFailed(URL, underlying: any Error)
    case notUTF8(URL)
    case writeFailed(URL, underlying: any Error)
}
