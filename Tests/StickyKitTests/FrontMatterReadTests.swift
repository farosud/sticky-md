import StickyKit
import Testing

@Suite struct FrontMatterReadTests {
    @Test func readsTheSpecSampleNote() throws {
        let document = try Fixture.document("spec-0.1-sample.md")
        let fields = document.frontMatter
        #expect(document.parseErrors.isEmpty)
        #expect(fields.specVersion == "0.1")
        #expect(fields.id == "01JEX7Q2K3M4N5P6R7S8T9V0WX")
        #expect(fields.title == "Launch checklist")
        #expect(fields.color == .named("yellow"))
        #expect(fields.pinned == true)
        #expect(fields.position == PositionHint(x: 120, y: 80, width: 280, height: 320, display: "primary"))
        #expect(fields.created == "2026-12-09T10:15:00-03:00")
        #expect(fields.updated == "2026-12-09T17:42:00-03:00")
        #expect(fields.remindAt == "2026-12-10T09:00:00-03:00")
        #expect(fields.tags == ["launch", "website"])
        #expect(fields.status == .open)
        #expect(fields.ai == AIOverride(provider: "local", model: "qwen3.5"))
        #expect(fields.type == nil)
        #expect(fields.agent == nil)
        #expect(
            fields.keys == [
                "spec_version", "id", "title", "color", "pinned", "position", "created", "updated", "remind_at",
                "tags", "status", "ai",
            ])
    }

    @Test func readsUnknownFieldsQuotingStylesAndComments() throws {
        let document = try Fixture.document("unknown-fields-comments.md")
        let fields = document.frontMatter
        #expect(document.parseErrors.isEmpty)
        #expect(fields.title == "Groceries: this week")
        #expect(fields.color == .hex("#FFEB3B"))
        #expect(fields.pinned == false)
        #expect(fields.tags == ["food", "home", "errands"])
        #expect(fields.value("x-sync-rev") == 42)
        #expect(fields.value("x_plugin") == ["enabled": true, "labels": ["one", "two"]])
        #expect(fields.value("future_field") == ["a": 1, "b": ["x", "y"]])
        #expect(fields.string("x-sync-rev") == nil)
        #expect(fields.value("missing") == nil)
        #expect(document.body == "# Groceries\n\n- [ ] Milk\n- [x] Bread\n")
    }

    @Test func readsBlockListsMapsAndBlockScalars() throws {
        let document = try Fixture.document("block-values.md")
        let fields = document.frontMatter
        #expect(document.parseErrors.isEmpty)
        #expect(fields.title == "A title folded over two lines")
        #expect(fields.tags == ["launch", "website"])
        #expect(fields.position == PositionHint(x: 120, y: 80.5, width: 280, height: 320, display: "primary"))
        #expect(fields.string("notes") == "line one\n# not a comment\nline three\n")
        #expect(fields.value("steps") == [["name": "first", "done": true], ["name": "second"]])
        #expect(fields.remindAt == "2026-12-10T09:00:00-03:00")
        #expect(fields.status == .done)
    }

    @Test func readsAgentNoteFields() throws {
        let fields = try Fixture.document("agent-result-blocks.md").frontMatter
        #expect(fields.type == .agent)
        #expect(fields.agent == "researcher")
        #expect(fields.ai == AIOverride(provider: "local", model: "openai/gpt-4o-mini"))
    }

    @Test func readsCRLFFrontMatter() throws {
        let document = try Fixture.document("crlf.md")
        #expect(document.parseErrors.isEmpty)
        #expect(document.frontMatter.title == "Written on Windows")
        #expect(document.frontMatter.color == .named("pink"))
        #expect(document.frontMatter.tags == ["a", "b"])
    }

    @Test func unquotedHexColorIsReportedAndEmpty() throws {
        let document = try Fixture.document("unquoted-hex-color.md")
        #expect(document.frontMatter.color == nil)
        #expect(document.frontMatter.string("color") == nil)
        #expect(document.frontMatter.value("color") == .null)
        #expect(document.parseErrors == [.invalidField(key: "color", line: 4, problem: .unquotedHexColor)])
        #expect(document.frontMatter.pinned == true)
    }

    @Test func invalidYAMLIsReportedLineByLineAndTheBodyStillLoads() throws {
        let document = try Fixture.document("invalid-yaml.md")
        #expect(
            document.parseErrors == [
                .invalidField(key: "spec_version", line: 2, problem: .expectedString),
                .unreadableValue(key: "title", line: 3),
                .malformedFrontMatterLine(line: 4),
                .unreadableValue(key: "tags", line: 5),
                .invalidField(key: "pinned", line: 6, problem: .expectedBool),
                .invalidField(key: "status", line: 7, problem: .unknownStatus),
                .duplicateKey(key: "id", line: 9),
                .invalidField(key: "color", line: 10, problem: .invalidColor),
                .unreadableValue(key: "anchor", line: 11),
            ])
        let fields = document.frontMatter
        #expect(fields.specVersion == nil)
        #expect(fields.title == nil)
        #expect(fields.tags == nil)
        #expect(fields.pinned == nil)
        #expect(fields.status == nil)
        #expect(fields.color == nil)
        #expect(fields.id == "01JEX7Q2K3M4N5P6R7S8T9V0X3")
        #expect(document.body == "The body must still load.\n\n@ai fix my front matter\n")
        #expect(document.actions.map(\.instruction) == ["fix my front matter"])
    }

    @Test func plainScalarsResolveWithTheYAMLCoreSchema() {
        let document = NoteDocument(
            contents: """
                ---
                a: true
                b: False
                c: ~
                d:
                e: 12
                f: -3.5
                g: 0x1F
                h: yes
                i: "true"
                j: '12'
                k: 1e3
                l: 01JEX7Q2K3M4N5P6R7S8T9V0WX
                m: http://example.com/a#b
                n: it's fine # comment
                o: "tab\\tand \\"quote\\" and \\u00e9"
                p: 'it''s'
                q: []
                r: {}
                ---

                """)
        let fields = document.frontMatter
        #expect(document.parseErrors.isEmpty)
        #expect(fields.value("a") == true)
        #expect(fields.value("b") == false)
        #expect(fields.value("c") == .null)
        #expect(fields.value("d") == .null)
        #expect(fields.value("e") == 12)
        #expect(fields.value("f") == -3.5)
        #expect(fields.value("g") == 31)
        #expect(fields.value("h") == "yes")
        #expect(fields.value("i") == "true")
        #expect(fields.value("j") == "12")
        #expect(fields.value("k") == 1000.0)
        #expect(fields.value("l") == "01JEX7Q2K3M4N5P6R7S8T9V0WX")
        #expect(fields.value("m") == "http://example.com/a#b")
        #expect(fields.value("n") == "it's fine")
        #expect(fields.value("o") == "tab\tand \"quote\" and \u{e9}")
        #expect(fields.value("p") == "it's")
        #expect(fields.value("q") == .list([]))
        #expect(fields.value("r") == .map([]))
    }

    @Test func wrongTypesForKnownFieldsAreReported() {
        let document = NoteDocument(
            contents: "---\nid: 123\ntags: [a, 2]\nai: local\ntype: sticky\ncolor: \"\"\ntitle:\n---\n")
        #expect(
            document.parseErrors == [
                .invalidField(key: "id", line: 2, problem: .expectedString),
                .invalidField(key: "tags", line: 3, problem: .expectedStringList),
                .invalidField(key: "ai", line: 4, problem: .expectedMap),
                .invalidField(key: "color", line: 6, problem: .invalidColor),
            ])
        #expect(document.frontMatter.type == .plain)
        #expect(document.frontMatter.title == nil)
    }

    @Test func aNoteWithoutFrontMatterHasNoFields() throws {
        let document = try Fixture.document("no-front-matter.md")
        #expect(!document.hasFrontMatter)
        #expect(document.frontMatter.entries.isEmpty)
        #expect(document.frontMatter.title == nil)
        #expect(document.parseErrors.isEmpty)
    }
}
