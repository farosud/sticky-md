import StickyKit
import Testing

@Suite struct ActionTests {
    @Test func findsActionsAndTheirResultBlocksInAnAgentNote() throws {
        let document = try Fixture.document("agent-result-blocks.md")
        let actions = document.actions
        #expect(actions.map(\.lineIndex) == [2, 10, 14, 18, 22])
        #expect(actions.map(\.kind) == [.agent("researcher"), .ai, .ai, .agent("researcher"), .ai])
        #expect(
            actions.map(\.instruction) == [
                "find three sources on sticky note apps", "summarize the sources above", "draft a reply",
                "no result yet for this one", "",
            ])
        #expect(
            actions.map { $0.result?["id"] } == [
                "01JF0000000000000000000001", "01JF0000000000000000000002", "01JF0000000000000000000003", nil, nil,
            ])
        #expect(document.resultBlocks.count == 3)
        #expect(document.parseErrors.isEmpty)
    }

    @Test func parsesResultMarkerAttributesIncludingQuotedValues() throws {
        let blocks = try Fixture.document("agent-result-blocks.md").resultBlocks
        let first = try #require(blocks.first)
        #expect(first.lines == 3...8)
        #expect(first.attributes.map(\.key) == ["id", "status", "agent", "model", "at"])
        #expect(first["status"] == "done")
        #expect(first["agent"] == "researcher")
        #expect(first["model"] == "openai/gpt-4o-mini")
        #expect(first["at"] == "2026-12-10T09:30:00-03:00")
        #expect(first["provider"] == nil)
        #expect(
            first.content
                == "1. First source\n2. Second source\n\n@ai this line is part of the result, not an action\n")

        let failed = blocks[1]
        #expect(failed["status"] == "failed")
        #expect(failed["error"] == "timed out after 15m: \"no reply\"")
        #expect(failed.content.isEmpty)
        #expect(blocks[2]["status"] == "pending")
    }

    @Test func ignoresActionsAndResultMarkersInsideCodeFences() throws {
        let document = try Fixture.document("code-fence-action.md")
        #expect(document.actions.map(\.lineIndex) == [17, 26])
        #expect(document.actions.map(\.instruction) == ["this one is real", "this one is real too"])
        #expect(document.actions.allSatisfy { $0.kind == .ai && $0.result == nil })
        #expect(document.resultBlocks.isEmpty)
        #expect(document.parseErrors.isEmpty)
    }

    @Test func findsActionsInACRLFNoteAndInANoteWithoutFrontMatter() throws {
        let crlf = try Fixture.document("crlf.md")
        #expect(crlf.actions.map(\.lineIndex) == [4])
        #expect(crlf.actions.first?.instruction == "check this")
        #expect(crlf.actions.first?.result?.content == "Checked.\r\n")

        let plain = try Fixture.document("no-front-matter.md")
        #expect(plain.actions.map(\.lineIndex) == [8])
        #expect(plain.actions.first?.instruction == "tidy this up")
    }

    @Test func recognizesActionLines() {
        let cases: [(line: String, kind: ActionLine.Kind, instruction: String)] = [
            ("@ai do it", .ai, "do it"),
            ("/do do it", .ai, "do it"),
            ("@ai\tdo it  ", .ai, "do it"),
            ("/do", .ai, ""),
            ("@writer-2 draft", .agent("writer-2"), "draft"),
            ("@7up pour", .agent("7up"), "pour"),
        ]
        for (line, kind, instruction) in cases {
            let actions = NoteDocument(contents: line + "\n").actions
            #expect(actions.count == 1, "\(line)")
            #expect(actions.first?.kind == kind, "\(line)")
            #expect(actions.first?.instruction == instruction, "\(line)")
            #expect(actions.first?.lineIndex == 0, "\(line)")
        }
    }

    @Test(arguments: [
        "@ai: do it", "@aidan@example.com", "/docs/readme.md", "/done", " @ai indented", "- @ai in a list",
        "@Emi hello", "@-dash", "@", "@ ai", "@under_score x", "email@ai", "> @ai quoted",
    ])
    func doesNotTreatLookalikesAsActions(line: String) {
        #expect(NoteDocument(contents: line + "\n").actions.isEmpty)
    }

    @Test func anUnclosedFenceMakesTheRestOfTheBodyInert() {
        let document = NoteDocument(contents: "@ai before\n```\n@ai inside\n\n@ai still inside\n")
        #expect(document.actions.map(\.instruction) == ["before"])
    }

    @Test func aFenceIsNotClosedByAShorterOrDifferentFence() {
        let document = NoteDocument(contents: "````\n```\n@ai a\n~~~~\n@ai b\n```` \n@ai c\n")
        #expect(document.actions.map(\.instruction) == ["c"])
    }

    @Test func anUnclosedResultMarkerIsPlainTextAndReported() {
        let document = NoteDocument(
            contents: "---\ntitle: x\n---\n@ai first\n<!-- ai:result id=1 status=pending -->\n@ai second\n")
        #expect(document.resultBlocks.isEmpty)
        #expect(document.actions.map(\.instruction) == ["first", "second"])
        #expect(document.actions.first?.result == nil)
        #expect(document.parseErrors == [.unclosedResultBlock(line: 5)])
    }

    @Test func aResultBlockAttachesOnlyToTheActionRightAboveIt() {
        let document = NoteDocument(
            contents:
                "@ai one\n\n<!-- ai:result id=7 -->\nx\n<!-- /ai:result -->\n@ai two\n<!--ai:result-->\n<!--/ai:result-->\n"
        )
        #expect(document.actions.map { $0.result?.lines } == [nil, 6...7])
        #expect(document.resultBlocks.map(\.lines) == [2...4, 6...7])
        #expect(document.resultBlocks[1].attributes.isEmpty)
    }

    @Test func otherHTMLCommentsAreNotResultBlocks() {
        let document = NoteDocument(contents: "<!-- ai:results x=1 -->\n<!-- note -->\n@ai go\n<!-- /ai:result -->\n")
        #expect(document.resultBlocks.isEmpty)
        #expect(document.actions.map(\.lineIndex) == [2])
        #expect(document.parseErrors.isEmpty)
    }

    @Test func setBodyRescansActions() {
        var document = NoteDocument(contents: "---\ntitle: x\n---\nnothing here\n")
        #expect(document.actions.isEmpty)
        document.setBody("@helper do the thing\n")
        #expect(document.actions.map(\.kind) == [.agent("helper")])
    }
}
