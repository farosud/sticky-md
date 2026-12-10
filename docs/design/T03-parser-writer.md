# T03 design: note parser and line-patch writer

Ticket: `tickets/T03-stickykit-parser-writer.md`. Written before the implementation (AGENTS.md, "architect before
code").

## The one invariant
`NoteDocument(contents: s).serialized() == s` for every string `s`, byte for byte. Everything else is built so that
this cannot break: the document never stores a parsed model and re-prints it; it stores the original text and a
read-only view computed from it.

## Core data shape
```
NoteDocument
  bom: String                  "\u{FEFF}" or "" (kept, never part of the body)
  header: [TextLine]?          opening `---`, the front matter lines, closing `---`; nil = no front matter
  body: String                 every byte after the closing line (or the whole file)
  frontMatter: FrontMatter     derived from header, recomputed after each front matter mutation
  actions / resultBlocks       derived from body, recomputed after setBody

TextLine { text: String, terminator: String }   terminator is "\n", "\r\n" or "" (last line, no final newline)
```
`serialized()` is `bom + header lines + body`. A line that no mutation touched is the same `TextLine` value it was at
load, so its bytes cannot change. Lines are split on Unicode scalars (not `Character`), so CRLF and combining marks
are never regrouped.

Front matter exists only when line 1 is `---` and a later line is `---` (trailing spaces allowed on both). Otherwise
the whole file is the body, including a file that starts with `---` and never closes it.

## Reading front matter values
The inner lines are grouped into top-level **entries**: a `key:` line at column 0 plus its continuation lines
(indented lines, or `- item` lines at column 0 when the key has no inline value). Blank lines and comments between
entries belong to nobody. An entry owns a range of lines; that range is what `set` replaces and `remove` deletes.

Values are read by a small built-in reader for the YAML subset that notes use: plain, single- and double-quoted
scalars (with escapes), flow lists and maps, block lists and maps, `|` and `>` block scalars, comments. Plain scalars
resolve with the YAML 1.2 core schema (`true`/`false`, `null`/`~`, ints, floats, else string).

**Why not Yams:** the ticket allows it for reading only. I chose no dependency because (1) AGENTS.md allows none so
far and the subset is small, (2) we need per-entry line ranges and the raw inline text anyway (to patch lines and to
detect `color: #FFEB3B`), which Yams does not give without a second pass, and (3) a value the reader cannot handle is
harmless: it is reported as `unreadableValue` and its lines are still preserved. Not supported, reported as
unreadable: anchors, aliases, tags, complex keys, multi-document streams.

## Public API
```swift
public struct NoteDocument: Sendable {
    public init(contents: String)                       // never fails
    public init(contentsOf url: URL) throws             // NoteFileError (.readFailed, .notUTF8)
    public var hasFrontMatter: Bool { get }
    public var frontMatter: FrontMatter { get }         // empty view when there is no front matter
    public var body: String { get }
    public var actions: [ActionLine] { get }
    public var resultBlocks: [ResultBlock] { get }
    public var parseErrors: [NoteParseError] { get }

    public mutating func set(_ key: String, to value: FrontMatterValue)
    public mutating func remove(_ key: String)
    public mutating func setBody(_ body: String)

    public func serialized() -> String
    public func write(to url: URL) throws               // NoteFileError.writeFailed; temp file + rename
}

public enum FrontMatterValue: Sendable, Equatable {     // literals: "s", true, 1, 1.5, ["a"], ["k": "v"], nil
    case null, string(String), bool(Bool), int(Int), double(Double)
    case list([FrontMatterValue]), map([Member])        // Member { key, value }, ordered
}

public struct FrontMatter: Sendable {
    public var entries: [Entry] { get }                 // Entry { key, value: FrontMatterValue?, line }
    public var keys: [String] { get }
    public func value(_ key: String) -> FrontMatterValue?
    public func string(_ key: String) -> String?
    public func bool(_ key: String) -> Bool?
    public func strings(_ key: String) -> [String]?
    // typed: specVersion, id, title, color: NoteColor?, pinned, created, updated, remindAt, tags,
    //        status: NoteStatus?, type: NoteType?, agent, ai: AIOverride?, position: PositionHint?,
    //        trashedFrom, trashedAt
}

public struct ActionLine: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case ai, agent(String) }
    public let lineIndex: Int                           // 0-based index into the body's lines
    public let kind: Kind
    public let instruction: String
    public let result: ResultBlock?                     // the block that starts on the next line, if any
}

public struct ResultBlock: Sendable, Equatable {
    public let lines: ClosedRange<Int>                  // body lines, opening marker ... closing marker
    public let attributes: [Attribute]                  // Attribute { key, value }, in file order
    public let content: String                          // raw text between the markers
    public subscript(key: String) -> String? { get }
}

public enum NoteParseError: Error, Equatable, Sendable {
    case malformedFrontMatterLine(line: Int)            // lines are 1-based file lines
    case duplicateKey(key: String, line: Int)
    case unreadableValue(key: String, line: Int)
    case invalidField(key: String, line: Int, problem: FieldProblem)
    case unclosedResultBlock(line: Int)
}
```
Loading never throws for content problems: the body and every byte are always available, and problems are listed in
`parseErrors`. Typed accessors return `nil` for a field whose value is missing or has the wrong type.

## Write rules
- `set` on an existing key replaces that entry's lines (the last occurrence if the key is duplicated, because that
  is the value readers see). A trailing `# comment` on a one-line entry is kept. The last replaced line keeps its
  original terminator; new lines use the terminator of the opening `---`.
- `set` on a missing key inserts right before the closing `---`.
- `set` on a note with no front matter creates `---`, the line, `---` in front of the untouched body, using the
  body's line ending (LF if the body has none).
- `remove` deletes every entry with that key, nothing else.
- `setBody` swaps the body. If the file ended on the closing `---` without a newline and the new body is not empty,
  the closing line gets a terminator (the only case where a second line changes).
- Safe form: a string is written plain only if it starts with a letter or `_`, contains only letters, digits, space
  and `_-./`, has no trailing space and is not a reserved word (`null`, `true`, `false`, `yes`, `no`, `on`, `off`,
  `y`, `n`, any case). Everything else is double-quoted, which covers timestamps, hex colors and `spec_version`.
  Lists are flow style with every string quoted: `["a", "b"]`. Maps are block style, two-space indent.

## Reader choices worth a review
- `color: #FFEB3B` reads as null (YAML comment) and is reported as `invalidField(color, .unquotedHexColor)`;
  `set("color", to: "#FFEB3B")` on that line drops the stray `#FFEB3B` comment instead of keeping it.
- Unquoted timestamps read as strings (YAML 1.2 has no timestamp type), so spec 0.1 notes keep working. Unquoted
  `spec_version: 0.1` is a float and is reported as `expectedString`.
- Actions must start at column 0 and the trigger must be followed by whitespace or the end of the line. `@ai` and
  `/do` are both `.ai`. Any other `@name` is `.agent(name)`; whether the name is registered is the caller's check
  (the registry lives in the folder config, T06/T09).
- A result block is an opening marker line and the next closing marker line. An opening marker with no closing
  marker is not a block (its lines stay plain text) and is reported as `unclosedResultBlock`; treating it as a
  block to the end of the file would make a later "replace the block" eat the rest of the note.
- Fences: up to three spaces of indent, three or more `` ` `` or `~`; closed by the same character, at least as
  many, alone on its line. An unclosed fence runs to the end of the body.

## Files
```
Sources/StickyKit/TextLine.swift            line splitting
Sources/StickyKit/NoteDocument.swift        storage, load, serialized
Sources/StickyKit/NoteDocument+Mutations.swift  set, remove, setBody
Sources/StickyKit/NoteDocument+File.swift   init(contentsOf:), atomic write(to:)
Sources/StickyKit/NoteErrors.swift          NoteParseError, FieldProblem, NoteFileError
Sources/StickyKit/FrontMatterValue.swift    the value enum and its literals
Sources/StickyKit/FrontMatter.swift         entries, accessors, typed fields, validation
Sources/StickyKit/YAMLReader.swift          internal: YAML subset reader
Sources/StickyKit/FrontMatterEncoder.swift  internal: safe-form writer for one entry
Sources/StickyKit/NoteBody.swift            ActionLine, ResultBlock, body scanner
Tests/StickyKitTests/Fixtures/*.md          byte-exact fixtures (copied as resources, `-text` in .gitattributes)
```
