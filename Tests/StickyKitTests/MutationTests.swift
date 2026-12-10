import StickyKit
import Testing

@Suite struct MutationTests {
    static let withFrontMatter = Fixture.names.filter { (try? Fixture.document($0).hasFrontMatter) ?? false }
    static let withUpdated = Fixture.names.filter { (try? Fixture.document($0).frontMatter.updated) != nil }

    // MARK: set, existing key

    @Test func setColorWritesAQuotedHexColorAndChangesOnlyThatLine() throws {
        var document = try Fixture.document("spec-0.1-sample.md")
        let before = rawLines(document.serialized())
        document.set("color", to: "#FFEB3B")
        let after = rawLines(document.serialized())
        #expect(before[4] == "color: yellow\n")
        #expect(after[4] == "color: \"#FFEB3B\"\n")
        #expect(changedLines(before, after) == [4])
        #expect(document.frontMatter.color == .hex("#FFEB3B"))
    }

    @Test func setColorRepairsAnUnquotedHexColor() throws {
        var document = try Fixture.document("unquoted-hex-color.md")
        let before = rawLines(document.serialized())
        document.set("color", to: "#FFEB3B")
        let after = rawLines(document.serialized())
        #expect(after[3] == "color: \"#FFEB3B\"\n")
        #expect(changedLines(before, after) == [3])
        #expect(document.frontMatter.color == .hex("#FFEB3B"))
        #expect(document.parseErrors.isEmpty)
    }

    @Test(arguments: withUpdated)
    func setUpdatedKeepsEveryOtherLineByteIdentical(name: String) throws {
        var document = try Fixture.document(name)
        let before = rawLines(document.serialized())
        let index = try #require(before.firstIndex { $0.hasPrefix("updated:") })
        let terminator = before[index].hasSuffix("\r\n") ? "\r\n" : "\n"
        document.set("updated", to: "2026-12-11T08:00:00-03:00")
        let after = rawLines(document.serialized())
        #expect(after[index] == "updated: \"2026-12-11T08:00:00-03:00\"" + terminator)
        #expect(changedLines(before, after) == [index])
        #expect(document.frontMatter.updated == "2026-12-11T08:00:00-03:00")
    }

    @Test func thereAreFixturesForTheParameterizedMutationTests() {
        #expect(Self.withUpdated.count >= 4)
        #expect(Self.withUpdated.contains("crlf.md"))
        #expect(Self.withFrontMatter.count >= 9)
    }

    @Test func setKeepsATrailingCommentOnTheLine() throws {
        var document = try Fixture.document("unknown-fields-comments.md")
        let before = rawLines(document.serialized())
        document.set("pinned", to: true)
        document.set("title", to: "Dinner")
        let after = rawLines(document.serialized())
        #expect(after[4] == "title: Dinner   # odd spacing and single quotes on purpose\n")
        #expect(after[7] == "pinned: true # keep off the top\n")
        #expect(changedLines(before, after) == [4, 7])
        #expect(document.frontMatter.pinned == true)
        #expect(document.frontMatter.title == "Dinner")
    }

    @Test func setReplacesAllLinesOfABlockValueAndNothingElse() throws {
        var document = try Fixture.document("block-values.md")
        let before = rawLines(document.serialized())
        document.set("tags", to: ["one", "two words"])
        let after = rawLines(document.serialized())
        #expect(Array(before[6...8]) == ["tags:\n", "- \"launch\"\n", "- website\n"])
        #expect(after == splice(before, replacing: 6..<9, with: ["tags: [\"one\", \"two words\"]\n"]))
        #expect(document.frontMatter.tags == ["one", "two words"])
    }

    @Test func setOnADuplicatedKeyReplacesTheOneReadersSee() {
        var document = NoteDocument(contents: "---\nid: a\ntitle: t\nid: b\n---\n")
        document.set("id", to: "c")
        #expect(document.serialized() == "---\nid: a\ntitle: t\nid: c\n---\n")
        #expect(document.frontMatter.id == "c")
    }

    @Test func setTwiceWithTheSameValueChangesNothingTheSecondTime() throws {
        var document = try Fixture.document("crlf.md")
        document.set("pinned", to: true)
        document.set("updated", to: "2026-12-11T08:00:00-03:00")
        let once = document.serialized()
        document.set("pinned", to: true)
        document.set("updated", to: "2026-12-11T08:00:00-03:00")
        #expect(Array(document.serialized().utf8) == Array(once.utf8))
    }

    // MARK: set, missing key

    @Test(arguments: withFrontMatter)
    func insertingAMissingKeyChangesOnlyTheInsertedLine(name: String) throws {
        var document = try Fixture.document(name)
        let before = rawLines(document.serialized())
        let closing = try #require(before.dropFirst().firstIndex { $0.hasPrefix("---") })
        let terminator = before[0].hasSuffix("\r\n") ? "\r\n" : "\n"
        document.set("trashed_at", to: "2026-12-12T09:00:00-03:00")
        var after = rawLines(document.serialized())
        #expect(after.count == before.count + 1)
        #expect(after[closing] == "trashed_at: \"2026-12-12T09:00:00-03:00\"" + terminator)
        after.remove(at: closing)
        #expect(changedLines(before, after).isEmpty)
        #expect(document.frontMatter.trashedAt == "2026-12-12T09:00:00-03:00")
    }

    @Test func setCreatesTheFrontMatterWhenTheNoteHasNone() throws {
        var plain = try Fixture.document("no-front-matter.md")
        plain.set("title", to: "Just a note")
        #expect(plain.serialized() == "---\ntitle: Just a note\n---\n" + (try Fixture.text("no-front-matter.md")))
        #expect(plain.hasFrontMatter)
        #expect(plain.frontMatter.title == "Just a note")
        #expect(plain.body == (try Fixture.text("no-front-matter.md")))

        var empty = try Fixture.document("empty.md")
        empty.set("pinned", to: true)
        #expect(empty.serialized() == "---\npinned: true\n---\n")

        var windows = NoteDocument(contents: "line one\r\nline two\r\n")
        windows.set("pinned", to: false)
        #expect(windows.serialized() == "---\r\npinned: false\r\n---\r\nline one\r\nline two\r\n")

        var marked = NoteDocument(contents: "\u{FEFF}text")
        marked.set("id", to: "abc")
        #expect(Array(marked.serialized().utf8) == Array("\u{FEFF}---\nid: abc\n---\ntext".utf8))
    }

    // MARK: safe form

    @Test(arguments: [
        ("yellow", "k: yellow"),
        ("Launch checklist", "k: Launch checklist"),
        ("Café del Mar", "k: Café del Mar"),
        ("openai/gpt-4o-mini", "k: openai/gpt-4o-mini"),
        ("#FFEB3B", "k: \"#FFEB3B\""),
        ("0.2", "k: \"0.2\""),
        ("2026-12-09T10:15:00-03:00", "k: \"2026-12-09T10:15:00-03:00\""),
        ("01JEX7Q2K3M4N5P6R7S8T9V0WX", "k: \"01JEX7Q2K3M4N5P6R7S8T9V0WX\""),
        ("Groceries: this week", "k: \"Groceries: this week\""),
        ("a #b", "k: \"a #b\""),
        ("true", "k: \"true\""),
        ("No", "k: \"No\""),
        ("null", "k: \"null\""),
        ("", "k: \"\""),
        (" padded", "k: \" padded\""),
        ("trailing ", "k: \"trailing \""),
        ("- item", "k: \"- item\""),
        ("it's", "k: \"it's\""),
        ("two\nlines\tand \"quotes\" and \\", "k: \"two\\nlines\\tand \\\"quotes\\\" and \\\\\""),
        ("bell\u{07}", "k: \"bell\\x07\""),
    ])
    func stringsAreQuotedWhenTheyNeedIt(value: String, line: String) {
        var document = NoteDocument(contents: "---\n---\n")
        document.set("k", to: .string(value))
        #expect(document.serialized() == "---\n\(line)\n---\n")
        #expect(document.frontMatter.string("k") == value)
        #expect(document.parseErrors.isEmpty)
    }

    @Test func otherValuesAreWrittenInTheSafeForm() {
        var document = NoteDocument(contents: "---\n---\n")
        document.set("pinned", to: true)
        document.set("count", to: 42)
        document.set("ratio", to: 1.5)
        document.set("nothing", to: nil)
        document.set("tags", to: ["a", "b"])
        document.set("none", to: [])
        document.set("mixed", to: [1, false, "x", ["name": "first"]])
        document.set("ai", to: ["provider": "local", "model": "openai/gpt-4o-mini"])
        document.set("deep", to: ["a": ["b": "0.2", "c": ["x"]], "d": [:]])
        document.set("my key", to: "v")
        #expect(
            document.serialized() == """
                ---
                pinned: true
                count: 42
                ratio: 1.5
                nothing: null
                tags: ["a", "b"]
                none: []
                mixed: [1, false, "x", {"name": "first"}]
                ai:
                  provider: local
                  model: openai/gpt-4o-mini
                deep:
                  a:
                    b: "0.2"
                    c: ["x"]
                  d: {}
                "my key": v
                ---

                """)
        let fields = document.frontMatter
        #expect(document.parseErrors.isEmpty)
        #expect(fields.pinned == true)
        #expect(fields.value("count") == 42)
        #expect(fields.value("ratio") == 1.5)
        #expect(fields.value("nothing") == .null)
        #expect(fields.tags == ["a", "b"])
        #expect(fields.value("none") == [])
        #expect(fields.value("mixed") == [1, false, "x", ["name": "first"]])
        #expect(fields.ai == AIOverride(provider: "local", model: "openai/gpt-4o-mini"))
        #expect(fields.value("deep") == ["a": ["b": "0.2", "c": ["x"]], "d": [:]])
        #expect(fields.value("my key") == "v")
    }

    @Test func replacingABlockMapWithABlockMapKeepsTheNeighbours() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = rawLines(document.serialized())
        document.set("ai", to: ["provider": "remote", "model": "example/model-1", "extra": true])
        let after = rawLines(document.serialized())
        let replacement = ["ai:\n", "  provider: remote\n", "  model: example/model-1\n", "  extra: true\n"]
        #expect(after == splice(before, replacing: 8..<11, with: replacement))
    }

    // MARK: remove

    @Test func removeDeletesOnlyThatEntrysLines() throws {
        var document = try Fixture.document("unknown-fields-comments.md")
        let before = rawLines(document.serialized())
        document.remove("x_plugin")
        let withoutPlugin = splice(before, replacing: 9..<15)
        #expect(rawLines(document.serialized()) == withoutPlugin)
        #expect(before[9] == "x_plugin:\n")
        #expect(before[14] == "    - two\n")
        #expect(document.frontMatter.value("x_plugin") == nil)

        document.remove("status")
        #expect(withoutPlugin[12] == "status: open\n")
        #expect(rawLines(document.serialized()) == splice(withoutPlugin, replacing: 12..<13))
    }

    @Test func removeDeletesEveryDuplicateAndIgnoresMissingKeys() throws {
        var document = NoteDocument(contents: "---\r\nid: a\r\ntitle: t\r\nid: b\r\n---\r\nbody")
        document.remove("id")
        #expect(document.serialized() == "---\r\ntitle: t\r\n---\r\nbody")
        document.remove("id")
        document.remove("nope")
        #expect(document.serialized() == "---\r\ntitle: t\r\n---\r\nbody")
        document.remove("title")
        #expect(document.serialized() == "---\r\n---\r\nbody")
        #expect(document.hasFrontMatter)

        var plain = try Fixture.document("no-front-matter.md")
        plain.remove("title")
        #expect(plain.serialized() == (try Fixture.text("no-front-matter.md")))
    }

    // MARK: setBody

    @Test(arguments: withFrontMatter)
    func setBodyKeepsTheFrontMatterBytes(name: String) throws {
        var document = try Fixture.document(name)
        let original = document.serialized()
        let header = String(original.unicodeScalars.dropLast(document.body.unicodeScalars.count))
        guard name != "front-matter-only.md" else { return }
        document.setBody("new body\r\nno final newline")
        #expect(Array(document.serialized().utf8) == Array((header + "new body\r\nno final newline").utf8))
        #expect(document.body == "new body\r\nno final newline")
        document.setBody("")
        #expect(Array(document.serialized().utf8) == Array(header.utf8))
    }

    @Test func setBodyAddsANewlineAfterAClosingLineThatHadNone() throws {
        var document = try Fixture.document("front-matter-only.md")
        document.setBody("")
        #expect(document.serialized() == "---\ntitle: \"Front matter only\"\n---")
        document.setBody("hello\n")
        #expect(document.serialized() == "---\ntitle: \"Front matter only\"\n---\nhello\n")
        #expect(document.body == "hello\n")
    }

    @Test func setBodyOnANoteWithoutFrontMatterReplacesTheWholeText() throws {
        var document = try Fixture.document("no-front-matter.md")
        document.setBody("only this")
        #expect(document.serialized() == "only this")
        #expect(!document.hasFrontMatter)
    }

    // MARK: damaged notes

    @Test func mutatingANoteWithInvalidYAMLKeepsTheBrokenLinesAsTheyAre() throws {
        var document = try Fixture.document("invalid-yaml.md")
        let before = rawLines(document.serialized())
        document.set("pinned", to: true)
        document.set("updated", to: "2026-12-11T08:00:00-03:00")
        var after = rawLines(document.serialized())
        #expect(after[5] == "pinned: true\n")
        #expect(after[11] == "updated: \"2026-12-11T08:00:00-03:00\"\n")
        after.remove(at: 11)
        #expect(changedLines(before, after) == [5])
        #expect(!document.parseErrors.contains(.invalidField(key: "pinned", line: 6, problem: .expectedBool)))
        #expect(document.parseErrors.contains(.malformedFrontMatterLine(line: 4)))
    }
}
