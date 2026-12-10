import StickyKit
import Testing

@Suite struct ResultBlockWriteTests {
    /// The file line index of the first body line of `agent-result-blocks.md`.
    private let bodyStart = 12
    private let at = "2026-12-10T10:00:00-03:00"

    private func pending(_ id: String = "new-1") -> ActionResult {
        ActionResult(id: id, status: .pending, runner: .provider("local"), model: "llama3.2", at: at)
    }

    // MARK: insert

    @Test func insertAddsAPendingBlockRightBelowTheActionLineAndNothingElse() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = rawLines(document.serialized())
        #expect(before[bodyStart + 18] == "@researcher no result yet for this one\n")

        try document.insertResult(pending(), belowActionAt: 18)

        let marker = "<!-- ai:result id=new-1 status=pending provider=local model=llama3.2 at=\(at) -->\n"
        let expected = splice(
            before, replacing: (bodyStart + 19)..<(bodyStart + 19), with: [marker, "<!-- /ai:result -->\n"])
        #expect(rawLines(document.serialized()) == expected)

        let action = try #require(document.actions.first { $0.lineIndex == 18 })
        #expect(action.result?.id == "new-1")
        #expect(action.result?.status == .pending)
        #expect(action.result?.content == "")
        #expect(document.resultBlocks.count == 4)
        #expect(document.parseErrors.isEmpty)
    }

    @Test func insertWritesAnAgentRunnerAndLeavesOutAMissingModel() throws {
        var document = NoteDocument(contents: "@grok-pm draft the copy\nmore text\n")
        try document.insertResult(
            ActionResult(id: "a1", status: .pending, runner: .agent("grok-pm"), at: "2026-12-10T13:00:00Z"),
            belowActionAt: 0)
        #expect(
            document.serialized() == """
                @grok-pm draft the copy
                <!-- ai:result id=a1 status=pending agent=grok-pm at=2026-12-10T13:00:00Z -->
                <!-- /ai:result -->
                more text

                """)
    }

    @Test func insertBelowALastLineWithNoNewlineKeepsTheFileWithoutAFinalNewline() throws {
        var document = NoteDocument(contents: "---\r\nid: \"x\"\r\n---\r\n@ai do it")
        try document.insertResult(pending(), belowActionAt: 0)
        let marker = "<!-- ai:result id=new-1 status=pending provider=local model=llama3.2 at=\(at) -->"
        #expect(document.serialized() == "---\r\nid: \"x\"\r\n---\r\n@ai do it\r\n\(marker)\r\n<!-- /ai:result -->")
        #expect(document.actions.first?.result?.id == "new-1")

        var plain = NoteDocument(contents: "/do it")
        try plain.insertResult(pending(), belowActionAt: 0)
        #expect(plain.serialized() == "/do it\n\(marker)\n<!-- /ai:result -->")
    }

    @Test func insertRefusesLinesThatAreNotFreeActionLines() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = document.serialized()
        #expect(throws: ResultBlockError.notAnActionLine(0)) {
            try document.insertResult(pending(), belowActionAt: 0)
        }
        // Body line 7 is an `@ai` line inside a result block: inert.
        #expect(throws: ResultBlockError.notAnActionLine(7)) {
            try document.insertResult(pending(), belowActionAt: 7)
        }
        #expect(throws: ResultBlockError.notAnActionLine(999)) {
            try document.insertResult(pending(), belowActionAt: 999)
        }
        #expect(throws: ResultBlockError.actionHasResult(line: 10)) {
            try document.insertResult(pending(), belowActionAt: 10)
        }
        #expect(throws: ResultBlockError.duplicateID("01JF0000000000000000000001")) {
            try document.insertResult(pending("01JF0000000000000000000001"), belowActionAt: 18)
        }
        #expect(document.serialized() == before)

        var fenced = try Fixture.document("code-fence-action.md")
        let inFence = try #require(rawLines(fenced.body).firstIndex { $0.hasPrefix("@ai") || $0.hasPrefix("/do") })
        #expect(!fenced.actions.contains { $0.lineIndex == inFence })
        #expect(throws: ResultBlockError.notAnActionLine(inFence)) {
            try fenced.insertResult(pending(), belowActionAt: inFence)
        }
    }

    // MARK: replace

    @Test func finishingAPendingBlockChangesOnlyTheBlocksLines() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = rawLines(document.serialized())
        let id = "01JF0000000000000000000003"
        #expect(document.resultBlock(id: id)?.lines == 15...16)

        try document.replaceResult(
            ActionResult(
                id: id, status: .done, runner: .provider("local"), model: "llama3.2", at: at,
                content: "Dear team,\n\nThanks!"))

        let expected = splice(
            before, replacing: (bodyStart + 15)..<(bodyStart + 17),
            with: [
                "<!-- ai:result id=\(id) status=done provider=local model=llama3.2 at=\(at) -->\n",
                "Dear team,\n", "\n", "Thanks!\n", "<!-- /ai:result -->\n",
            ])
        #expect(rawLines(document.serialized()) == expected)
        let block = try #require(document.resultBlock(id: id))
        #expect(block.status == .done)
        #expect(block.content == "Dear team,\n\nThanks!\n")
        #expect(document.resultBlocks.count == 3)
    }

    @Test func aRerunReplacesTheBlockFoundByIdAndKeepsTheId() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = rawLines(document.serialized())
        let id = "01JF0000000000000000000001"

        try document.replaceResult(ActionResult(id: id, status: .pending, runner: .agent("researcher"), at: at))

        let expected = splice(
            before, replacing: (bodyStart + 3)..<(bodyStart + 9),
            with: ["<!-- ai:result id=\(id) status=pending agent=researcher at=\(at) -->\n", "<!-- /ai:result -->\n"])
        #expect(rawLines(document.serialized()) == expected)
        #expect(document.resultBlocks.map(\.id).filter { $0 == id }.count == 1)
        #expect(document.actions.first?.result?.id == id)

        try document.replaceResult(
            ActionResult(id: id, status: .done, runner: .agent("researcher"), at: at, content: "Again.\n"))
        #expect(document.resultBlock(id: id)?.content == "Again.\n")
        #expect(document.resultBlocks.count == 3)
    }

    @Test func onlyAPendingBlockCanBeFinished() throws {
        var document = try Fixture.document("agent-result-blocks.md")
        let before = document.serialized()
        let done = ActionResult(
            id: "01JF0000000000000000000001", status: .done, runner: .agent("researcher"), at: at, content: "x")
        #expect(throws: ResultBlockError.notPending(id: done.id)) { try document.replaceResult(done) }
        let failed = ActionResult(
            id: "01JF0000000000000000000002", status: .failed, runner: .provider("local"), at: at, error: "timeout")
        #expect(throws: ResultBlockError.notPending(id: failed.id)) { try document.replaceResult(failed) }
        #expect(throws: ResultBlockError.unknownID("nope")) { try document.replaceResult(pending("nope")) }
        #expect(document.serialized() == before)
    }

    @Test func replaceRefusesAnIdThatTwoBlocksShare() throws {
        let block = "<!-- ai:result id=dup status=pending provider=local at=\(at) -->\n<!-- /ai:result -->\n"
        var document = NoteDocument(contents: "@ai one\n\(block)\n@ai two\n\(block)")
        #expect(throws: ResultBlockError.duplicateID("dup")) { try document.replaceResult(pending("dup")) }
    }

    @Test func escapesCommentEndsSoAResultCanNeverLookLikeAMarker() throws {
        var document = NoteDocument(contents: "@ai explain arrows\n\n@ai second\n")
        try document.insertResult(pending("a1"), belowActionAt: 0)
        let content = "Use --> for arrows.\n<!-- /ai:result -->\n@ai not an action\n<!-- ai:result id=x -->\n--->"
        try document.replaceResult(
            ActionResult(id: "a1", status: .done, runner: .provider("local"), at: at, content: content))

        let block = try #require(document.resultBlock(id: "a1"))
        #expect(!block.content.contains("-->"))
        #expect(
            block.content
                == "Use --&gt; for arrows.\n<!-- /ai:result --&gt;\n@ai not an action\n<!-- ai:result id=x --&gt;\n---&gt;\n"
        )
        #expect(block.displayContent == content + "\n")
        #expect(document.resultBlocks.count == 1)
        #expect(document.actions.map(\.instruction) == ["explain arrows", "second"])
        #expect(document.parseErrors.isEmpty)
        #expect(document.serialized().hasSuffix("<!-- /ai:result -->\n\n@ai second\n"))
    }

    @Test func writesAnErrorReasonThatReadsBackAndFitsOnTheMarkerLine() throws {
        var document = NoteDocument(contents: "@ai go\n")
        try document.insertResult(pending("a1"), belowActionAt: 0)
        let reason = "HTTP 500: said \"no\" at C:\\path\r\nline two --> end\t."
        try document.replaceResult(
            ActionResult(id: "a1", status: .failed, runner: .provider("local"), at: at, error: reason))

        let lines = rawLines(document.serialized())
        #expect(lines.count == 3)
        #expect(
            lines[1]
                == "<!-- ai:result id=a1 status=failed provider=local at=\(at) "
                + "error=\"HTTP 500: said \\\"no\\\" at C:\\\\path line two --&gt; end .\" -->\n")
        let block = try #require(document.resultBlock(id: "a1"))
        #expect(block["error"] == "HTTP 500: said \"no\" at C:\\path line two --&gt; end .")
        #expect(block.status == .failed)

        var long = NoteDocument(contents: "@ai go\n")
        try long.insertResult(
            ActionResult(
                id: "a2", status: .failed, runner: .provider("local"), at: at,
                error: String(repeating: "x", count: 500)),
            belowActionAt: 0)
        #expect(long.resultBlock(id: "a2")?["error"]?.count == 200)

        var blank = NoteDocument(contents: "@ai go\n")
        try blank.insertResult(
            ActionResult(id: "a3", status: .failed, runner: .provider("local"), at: at, error: " \n"),
            belowActionAt: 0)
        #expect(blank.resultBlock(id: "a3")?["error"] == "unknown")
    }

    @Test func keepsUnknownMarkerAttributesWhenABlockIsReplaced() throws {
        let marker = "<!-- ai:result id=a1 trace=\"run 7\" status=pending provider=local at=\(at) cost=0.01 -->"
        var document = NoteDocument(contents: "@ai go\n\(marker)\n<!-- /ai:result -->\n")
        try document.replaceResult(
            ActionResult(
                id: "a1", status: .done, runner: .provider("openrouter"), model: "openai/gpt-4o-mini", at: at,
                content: "ok"))
        let block = try #require(document.resultBlock(id: "a1"))
        #expect(block.attributes.map(\.key) == ["id", "status", "provider", "model", "at", "trace", "cost"])
        #expect(block["trace"] == "run 7")
        #expect(block["cost"] == "0.01")
        #expect(block["provider"] == "openrouter")
    }

    @Test func replaceInACRLFNoteWritesCRLFAndKeepsEveryOtherByte() throws {
        var document = try Fixture.document("crlf.md")
        let before = rawLines(document.serialized())
        let block = try #require(document.resultBlocks.first)
        let id = try #require(block.id)
        let start = try #require(before.firstIndex { $0.hasPrefix("<!-- ai:result") })
        let end = try #require(before.firstIndex { $0.hasPrefix("<!-- /ai:result") })

        try document.replaceResult(ActionResult(id: id, status: .pending, runner: .provider("local"), at: at))
        try document.replaceResult(
            ActionResult(id: id, status: .done, runner: .provider("local"), at: at, content: "One\nTwo\r\nThree\rFour"))

        let expected = splice(
            before, replacing: start..<(end + 1),
            with: [
                "<!-- ai:result id=\(id) status=done provider=local at=\(at) -->\r\n", "One\r\n", "Two\r\n",
                "Three\r\n", "Four\r\n", before[end],
            ])
        #expect(rawLines(document.serialized()) == expected)
    }

    @Test(arguments: [
        ("id", ActionResult(id: "has space", status: .pending, runner: .provider("local"), at: "2026-12-10T10:00:00Z")),
        ("id", ActionResult(id: "", status: .pending, runner: .provider("local"), at: "2026-12-10T10:00:00Z")),
        (
            "id",
            ActionResult(
                id: String(repeating: "a", count: 65), status: .pending, runner: .provider("local"),
                at: "2026-12-10T10:00:00Z")
        ),
        (
            "provider",
            ActionResult(id: "a", status: .pending, runner: .provider("Not A Name"), at: "2026-12-10T10:00:00Z")
        ),
        ("agent", ActionResult(id: "a", status: .pending, runner: .agent("x -->"), at: "2026-12-10T10:00:00Z")),
        (
            "model",
            ActionResult(
                id: "a", status: .pending, runner: .provider("local"), model: "m-->", at: "2026-12-10T10:00:00Z")
        ),
        (
            "model",
            ActionResult(
                id: "a", status: .pending, runner: .provider("local"), model: "m\nx", at: "2026-12-10T10:00:00Z")
        ),
        (
            "model",
            ActionResult(id: "a", status: .pending, runner: .provider("local"), model: "", at: "2026-12-10T10:00:00Z")
        ),
        ("at", ActionResult(id: "a", status: .pending, runner: .provider("local"), at: "2026-12-10 10:00:00")),
        ("at", ActionResult(id: "a", status: .pending, runner: .provider("local"), at: "2026-12-10T10:00:00")),
        (
            "error",
            ActionResult(id: "a", status: .done, runner: .provider("local"), at: "2026-12-10T10:00:00Z", error: "boom")
        ),
    ])
    func refusesAResultThatDoesNotFitTheMarkerGrammar(key: String, result: ActionResult) throws {
        var document = NoteDocument(contents: "@ai go\n")
        #expect(throws: ResultBlockError.invalidAttribute(key: key)) {
            try document.insertResult(result, belowActionAt: 0)
        }
        #expect(document.serialized() == "@ai go\n")
    }

    @Test func aModelWithSpacesIsQuotedAndReadsBack() throws {
        var document = NoteDocument(contents: "@ai go\n")
        try document.insertResult(
            ActionResult(
                id: "a", status: .pending, runner: .provider("local"), model: "my model:7b", at: "2026-12-10T10:00:00Z"),
            belowActionAt: 0)
        #expect(document.serialized().contains(" model=\"my model:7b\" "))
        #expect(document.resultBlock(id: "a")?["model"] == "my model:7b")
    }
}
