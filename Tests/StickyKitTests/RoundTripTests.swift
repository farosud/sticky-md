import Foundation
import StickyKit
import Testing

@Suite struct RoundTripTests {
    @Test func theRequiredFixturesExist() {
        let required = [
            "spec-0.1-sample.md", "unknown-fields-comments.md", "crlf.md", "no-final-newline.md",
            "no-front-matter.md", "empty.md", "agent-result-blocks.md", "code-fence-action.md",
        ]
        #expect(Set(required).isSubset(of: Set(Fixture.names)))
    }

    @Test(arguments: Fixture.names)
    func loadAndSerializeIsByteIdentical(name: String) throws {
        let original = try Fixture.data(name)
        let document = try Fixture.document(name)
        #expect(Data(document.serialized().utf8) == original)
    }

    @Test(arguments: Fixture.names)
    func loadAndWriteIsByteIdentical(name: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent(name)
        try Fixture.document(name).write(to: target)
        #expect(try Data(contentsOf: target) == Fixture.data(name))
    }

    /// Guards the fixtures themselves: if a tool normalizes them, the round-trip tests would prove nothing.
    @Test func fixturesHaveTheBytesTheirNamesPromise() throws {
        let crlf = try Fixture.data("crlf.md")
        let lineFeeds = crlf.filter { $0 == 0x0A }.count
        #expect(lineFeeds > 5)
        #expect(crlf.filter { $0 == 0x0D }.count == lineFeeds)
        #expect(try Fixture.data("no-final-newline.md").last != 0x0A)
        #expect(try Fixture.data("front-matter-only.md").suffix(4) == Data("\n---".utf8))
        #expect(try Fixture.data("empty.md").isEmpty)
        #expect(try Fixture.data("bom.md").prefix(3) == Data([0xEF, 0xBB, 0xBF]))
        #expect(try Fixture.data("unknown-fields-comments.md").filter { $0 == 0x0D }.isEmpty)
    }

    @Test(arguments: [
        "", "\n", "\r\n", "---", "---\n", "---\n---", "---\n---\n", "---\r\n---\r\nbody",
        "---\ntitle: never closed\n", "a\rb\r\nc\n\r", "--- \ntitle: x\n---  \nbody", "\u{FEFF}",
        "\u{FEFF}plain", "---\n: bad\n\t\n  stray\n- item\n---\n", "e\u{301}\n\u{301}x\r\n\u{301}",
        "---\n\u{301}---\nx", "---\ntitle: \"a\n  b\"\n---\n", "---\nk: |\n  a\n\n  b\n\n---\n\n\n",
        "---\nmixed: 1\r\nendings: 2\n---\r\nbody\n", "@ai\n<!-- ai:result -->", "```\n@ai\n",
    ])
    func oddInputsRoundTrip(contents: String) {
        let document = NoteDocument(contents: contents)
        #expect(Array(document.serialized().utf8) == Array(contents.utf8))
    }

    @Test func frontMatterNeedsAnOpeningAndAClosingLine() {
        #expect(NoteDocument(contents: "---\ntitle: x\n---\nbody\n").hasFrontMatter)
        #expect(NoteDocument(contents: "---\n---").hasFrontMatter)

        let unclosed = NoteDocument(contents: "---\ntitle: x\nbody\n")
        #expect(!unclosed.hasFrontMatter)
        #expect(unclosed.body == "---\ntitle: x\nbody\n")
        #expect(unclosed.frontMatter.entries.isEmpty)

        let notFirstLine = NoteDocument(contents: "\n---\ntitle: x\n---\n")
        #expect(!notFirstLine.hasFrontMatter)
    }

    @Test func bodyIsEverythingAfterTheClosingLine() throws {
        #expect(try Fixture.document("spec-0.1-sample.md").body.hasPrefix("\n## Launch checklist\n"))
        #expect(try Fixture.document("no-final-newline.md").body == "The last line has no newline")
        #expect(try Fixture.document("no-front-matter.md").body == Fixture.text("no-front-matter.md"))
        #expect(try Fixture.document("empty.md").body.isEmpty)
        #expect(try Fixture.document("front-matter-only.md").body.isEmpty)
        #expect(try Fixture.document("bom.md").body == "Body after a BOM.\n")
        #expect(try Fixture.document("crlf.md").body.hasPrefix("# Windows note\r\n"))
    }
}
