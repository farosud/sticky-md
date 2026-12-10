import StickyKit
import Testing

/// A small deterministic generator, so a failure reproduces on every machine.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        var mixed = state
        mixed ^= mixed >> 33
        mixed = mixed &* 0xFF51_AFD7_ED55_8CCD
        mixed ^= mixed >> 33
        return mixed
    }
}

/// Invariants checked on thousands of generated notes, many of them malformed on purpose.
@Suite struct PropertyTests {
    static let fragments = [
        "---", "---", "--- ", "title: x", "title: \"q # not a comment\" # comment", "color: #FFEB3B", "tags:", "- a",
        "  - b", "  nested: 1", "key: |", "  text", "# comment", "  # indented comment", "", "", "\t", "not yaml",
        "k: [a, b", "k: \"open", "k: 'it''s'", "pinned: true", "id: 1", "id: 2", "é: ü", "\u{301}", "```", "~~~~",
        "@ai go", "/do it", "@helper x", "<!-- ai:result id=1 status=done -->", "<!-- /ai:result -->", "text\rmore",
    ]
    static let terminators = ["\n", "\n", "\n", "\r\n", ""]

    static func randomNote(using generator: inout SeededGenerator) -> String {
        var text = Bool.random(using: &generator) ? "---\n" : ""
        for _ in 0..<Int.random(in: 0...14, using: &generator) {
            text += fragments.randomElement(using: &generator)!
            text += terminators.randomElement(using: &generator)!
        }
        return text
    }

    @Test func generatedNotesRoundTripAndSurviveMutations() {
        var generator = SeededGenerator(state: 20_261_210)
        var withFrontMatter = 0
        for _ in 0..<4000 {
            let contents = Self.randomNote(using: &generator)
            let original = Array(contents.utf8)
            var document = NoteDocument(contents: contents)
            guard Array(document.serialized().utf8) == original else {
                Issue.record("round trip changed bytes for \(contents.debugDescription)")
                return
            }
            let body = document.body
            let hadFrontMatter = document.hasFrontMatter
            if hadFrontMatter { withFrontMatter += 1 }

            document.set("zz_new", to: "0.2")
            guard document.frontMatter.string("zz_new") == "0.2", document.body == body else {
                Issue.record("inserted key did not read back for \(contents.debugDescription)")
                return
            }
            document.set("zz_new", to: ["a", "b"])
            guard document.frontMatter.strings("zz_new") == ["a", "b"] else {
                Issue.record("replaced key did not read back for \(contents.debugDescription)")
                return
            }
            document.remove("zz_new")
            if hadFrontMatter, Array(document.serialized().utf8) != original {
                Issue.record("set + remove did not restore the bytes of \(contents.debugDescription)")
                return
            }

            for key in ["title", "id", "tags", "k", "key"] {
                document.set(key, to: "New value")
                guard document.frontMatter.string(key) == "New value", document.body == body else {
                    Issue.record("set(\(key)) did not read back for \(contents.debugDescription)")
                    return
                }
            }
            let header = String(document.serialized().unicodeScalars.dropLast(body.unicodeScalars.count))
            document.setBody("")
            document.setBody(body)
            let expected = header + (header.unicodeScalars.last == "-" && !body.isEmpty ? "\n" : "") + body
            guard Array(document.serialized().utf8) == Array(expected.utf8) else {
                Issue.record("setBody changed the front matter of \(contents.debugDescription)")
                return
            }
        }
        #expect(withFrontMatter > 500)
    }

    @Test func anyStringWrittenBySetReadsBackTheSame() {
        var generator = SeededGenerator(state: 3)
        let alphabet = Array(
            "ab Z09_-./:#'\"\\[]{},&*!|>%@`?~\n\t\r é\u{301}\u{85}\u{2028}\u{FEFF}\u{1F600}\0".unicodeScalars)
        for _ in 0..<4000 {
            var view = String.UnicodeScalarView()
            for _ in 0..<Int.random(in: 0...12, using: &generator) {
                view.append(alphabet.randomElement(using: &generator)!)
            }
            let value = String(view)
            var document = NoteDocument(contents: "---\nbefore: 1\nafter: 2\n---\nbody\n")
            document.set("before", to: .string(value))
            document.set("list", to: [.string(value), "x"])
            document.set("map", to: ["inner": .string(value), value: "v"])
            let fields = document.frontMatter
            let readBack = fields.string("before").map { Array($0.unicodeScalars) }
            guard readBack == Array(value.unicodeScalars),
                fields.strings("list")?.first.map({ Array($0.unicodeScalars) }) == Array(value.unicodeScalars),
                fields.value("map")?["inner"]?.stringValue.map({ Array($0.unicodeScalars) })
                    == Array(value.unicodeScalars),
                fields.value("map")?[value] == "v", fields.value("after") == 2, document.parseErrors.isEmpty,
                rawLines(document.serialized()).count == 9
            else {
                Issue.record("\(value.debugDescription) did not survive: \(document.serialized().debugDescription)")
                return
            }
        }
    }
}
