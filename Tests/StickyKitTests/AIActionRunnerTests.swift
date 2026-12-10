import Foundation
import StickyKit
import Testing

/// A value a stub server handler can fill from its own thread.
private final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite struct AIActionRunnerTests {
    /// An obviously fake key; the tests assert it never reaches a file.
    private static let key = "sk-test-000"
    private static let time = "2026-12-10T09:00:00-03:00"

    private static let noteText = """
        ---
        spec_version: "0.2"
        id: "01JEX7Q2K3M4N5P6R7S8T9V0A4"
        title: "Groceries"
        updated: "2026-12-09T12:30:00Z"   # kept comment
        ---

        - [ ] Oat milk
        - [ ] Coffee

        @ai summarize the open items

        Last line.

        """
    /// The body line index of the `@ai` line in `noteText`.
    private static let actionLine = 4

    private static func configText(_ baseURL: URL) -> String {
        """
        spec_version: "0.2"
        default_provider: "stub"
        providers:
          - name: "stub"
            type: "openai-compatible"
            base_url: "\(baseURL.absoluteString)"
            api_key_ref: "keychain:stub-key"   # the key lives in the secret store
            model: "stub-model"
          - name: "keyless"
            type: "openai-compatible"
            base_url: "\(baseURL.absoluteString)"
            model: "local-model"
          - name: "from-env"
            type: "openai-compatible"
            base_url: "\(baseURL.absoluteString)"
            api_key_env: "STICKY_TEST_KEY"

        """
    }

    /// Writes the config and `note.md` into the sandbox and returns a runner with a fixed clock.
    private static func runner(
        _ sandbox: Sandbox, _ server: StubServer? = nil, baseURL: URL? = nil, note: String = noteText,
        secrets: FakeSecretStore = FakeSecretStore(["stub-key": key]), timeout: TimeInterval = 30,
        environment: [String: String] = [:]
    ) throws -> AIActionRunner {
        let base = try #require(baseURL ?? server?.baseURL)
        try sandbox.write("sticky.config.yml", configText(base))
        try sandbox.write("note.md", note)
        let config = try #require(try FolderConfig.load(from: sandbox.root))
        #expect(config.problems.isEmpty)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z"))
        return AIActionRunner(
            folder: sandbox.folder, config: config, secrets: secrets, client: OpenAICompatibleClient(timeout: timeout),
            environment: environment, timeZone: try #require(TimeZone(secondsFromGMT: -3 * 3600)), now: { now })
    }

    /// Fails if the key is anywhere in any file of the folder, and returns how many files were checked.
    @discardableResult
    private static func expectNoKeyOnDisk(_ sandbox: Sandbox, sourceLocation: SourceLocation = #_sourceLocation) throws
        -> Int
    {
        let files = try sandbox.files()
        for file in files {
            let found = try sandbox.data(file).range(of: Data(key.utf8)) != nil
            #expect(!found, "the key is in \(file)", sourceLocation: sourceLocation)
        }
        return files.count
    }

    // MARK: The whole run

    @Test func writesTheAnswerIntoAResultBlockBelowTheLineAndNoKeyReachesAnyFile() async throws {
        let server = try StubServer { _ in .answer("\nTwo items are open: oat milk and coffee.\n\n") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            let config = try sandbox.data("sticky.config.yml")

            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)

            #expect(outcome.status == .done)
            #expect(outcome.provider == "stub")
            #expect(outcome.model == "stub-model")
            #expect(outcome.error == nil)
            #expect(outcome.id.wholeMatch(of: #/[0-9A-HJKMNP-TV-Z]{26}/#) != nil)

            let before = rawLines(Self.noteText)
            var expected = splice(
                before, replacing: 11..<11,
                with: [
                    "<!-- ai:result id=\(outcome.id) status=done provider=stub model=stub-model at=\(Self.time) -->\n",
                    "Two items are open: oat milk and coffee.\n", "<!-- /ai:result -->\n",
                ])
            expected[4] = "updated: \"\(Self.time)\"   # kept comment\n"
            #expect(rawLines(try sandbox.text("note.md")) == expected)

            let request = try #require(server.requests.first)
            #expect(server.requests.count == 1)
            #expect(request.path == "/v1/chat/completions")
            #expect(request.headers["authorization"] == "Bearer \(Self.key)")
            #expect(request.json?["model"] as? String == "stub-model")
            let messages = try #require(request.json?["messages"] as? [[String: String]])
            #expect(messages.map { $0["role"] } == ["system", "user"])
            let prompt = try #require(messages.last?["content"])
            #expect(prompt.contains("Instruction: summarize the open items"))
            #expect(prompt.contains("- [ ] Oat milk"))
            #expect(prompt.contains("Note title: Groceries"))

            #expect(try sandbox.files() == ["note.md", "sticky.config.yml"])
            #expect(try sandbox.data("sticky.config.yml") == config)
            #expect(try Self.expectNoKeyOnDisk(sandbox) == 2)
        }
    }

    @Test func thePendingBlockIsOnDiskWhileTheProviderAnswers() async throws {
        let seen = Box<String>()
        let noteURL = Box<URL>()
        let server = try StubServer { _ in
            seen.value = noteURL.value.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            return .answer("Done.")
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            noteURL.value = sandbox.url("note.md")

            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)

            let during = NoteDocument(contents: try #require(seen.value))
            let pending = try #require(during.resultBlock(id: outcome.id))
            #expect(pending.status == .pending)
            #expect(pending.content.isEmpty)
            #expect(pending["provider"] == "stub")
            #expect(during.actions.first?.result?.id == outcome.id)
            #expect(!(seen.value ?? "").contains(Self.key))
        }
    }

    @Test func aRerunReplacesTheBlockAndKeepsItsId() async throws {
        let count = Box<Int>()
        let server = try StubServer { _ in
            let next = (count.value ?? 0) + 1
            count.value = next
            return .answer("Answer \(next)")
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            let first = try await runner.run(path: "note.md", actionLine: Self.actionLine)
            let afterFirst = rawLines(try sandbox.text("note.md"))

            let second = try await runner.run(path: "note.md", actionLine: Self.actionLine, model: "other-model")

            #expect(second.id == first.id)
            let document = try sandbox.folder.read("note.md").document
            #expect(document.resultBlocks.count == 1)
            #expect(document.resultBlocks.first?.content == "Answer 2\n")
            #expect(document.resultBlocks.first?["model"] == "other-model")
            let afterSecond = rawLines(try sandbox.text("note.md"))
            #expect(changedLines(afterFirst, afterSecond) == [11, 12])
            // The first answer was in the note that the second request carried.
            let prompt = (server.requests.last?.json?["messages"] as? [[String: String]])?.last?["content"]
            #expect(prompt?.contains("Answer 1") == true)
        }
    }

    // MARK: Failures of the provider

    @Test func aFailingProviderGivesAFailedBlockWithTheKeyRedacted() async throws {
        let server = try StubServer { request in
            .error(status: 401, message: "Incorrect API key provided: \(request.headers["authorization"] ?? "")")
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)

            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)

            #expect(outcome.status == .failed)
            #expect(outcome.error == "HTTP 401: Incorrect API key provided: Bearer [redacted]")
            let block = try #require(try sandbox.folder.read("note.md").document.resultBlock(id: outcome.id))
            #expect(block.status == .failed)
            #expect(block["error"] == outcome.error)
            #expect(block.content.isEmpty)
            #expect(server.requests.first?.headers["authorization"] == "Bearer \(Self.key)")
            try Self.expectNoKeyOnDisk(sandbox)
        }
    }

    @Test func anAnswerThatEchoesTheKeyIsRedactedBeforeItIsWritten() async throws {
        let server = try StubServer { request in .answer("You sent \(request.headers["authorization"] ?? "") -->") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)
            let block = try #require(try sandbox.folder.read("note.md").document.resultBlock(id: outcome.id))
            #expect(block.content == "You sent Bearer [redacted] --&gt;\n")
            try Self.expectNoKeyOnDisk(sandbox)
        }
    }

    @Test func aTimeoutGivesAFailedBlockWithErrorTimeout() async throws {
        let server = try StubServer { _ in
            var response = StubServer.Response.answer("too late")
            response.delay = 3
            return response
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server, timeout: 0.3)
            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)
            #expect(outcome.status == .failed)
            #expect(outcome.error == "timeout")
            let text = try sandbox.text("note.md")
            #expect(text.contains("status=failed provider=stub model=stub-model at=\(Self.time) error=timeout -->\n"))
        }
    }

    @Test func aRefusedConnectionGivesAFailedBlock() async throws {
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, baseURL: refusingBaseURL)
            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)
            #expect(outcome.status == .failed)
            #expect(outcome.error == "connection refused")
            #expect(try sandbox.text("note.md").contains(" error=\"connection refused\" -->\n"))
            try Self.expectNoKeyOnDisk(sandbox)
        }
    }

    // MARK: Provider, model and key

    @Test func theNotesProviderWinsOverTheDefaultAndTheArgumentWinsOverBoth() async throws {
        let server = try StubServer { _ in .answer("ok") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let note = Self.noteText.replacingOccurrences(
                of: "title: \"Groceries\"\n", with: "title: \"Groceries\"\nai:\n  provider: \"keyless\"\n")
            let secrets = FakeSecretStore(["stub-key": Self.key])
            let runner = try Self.runner(sandbox, server, note: note, secrets: secrets)
            let line = Self.actionLine

            let fromNote = try await runner.run(path: "note.md", actionLine: line)
            #expect(fromNote.provider == "keyless")
            #expect(fromNote.model == "local-model")
            #expect(server.requests.last?.headers["authorization"] == nil)
            #expect(secrets.askedNames.isEmpty)

            let fromArgument = try await runner.run(path: "note.md", actionLine: line, provider: "stub", model: "big")
            #expect(fromArgument.provider == "stub")
            #expect(fromArgument.model == "big")
            #expect(server.requests.last?.headers["authorization"] == "Bearer \(Self.key)")
            #expect(server.requests.last?.json?["model"] as? String == "big")
            #expect(secrets.askedNames == ["stub-key"])
            let block = try #require(try sandbox.folder.read("note.md").document.resultBlocks.first)
            #expect(block["provider"] == "stub")
            #expect(block["model"] == "big")
            try Self.expectNoKeyOnDisk(sandbox)
        }
    }

    @Test func readsAPIKeyEnvFromTheEnvironmentTheRunnerWasGiven() async throws {
        let server = try StubServer { _ in .answer("ok") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server, environment: ["STICKY_TEST_KEY": Self.key])
            let outcome = try await runner.run(
                path: "note.md", actionLine: Self.actionLine, provider: "from-env", model: "m")
            #expect(outcome.status == .done)
            #expect(server.requests.first?.headers["authorization"] == "Bearer \(Self.key)")
            try Self.expectNoKeyOnDisk(sandbox)
        }
    }

    @Test func nothingIsWrittenOrSentWhenTheActionCannotBeDispatched() async throws {
        let server = try StubServer { _ in .answer("never") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server, secrets: FakeSecretStore())
            let line = Self.actionLine

            await #expect(throws: ProviderKeyError.secretNotFound(name: "stub-key")) {
                try await runner.run(path: "note.md", actionLine: line)
            }
            await #expect(throws: ProviderResolutionError.unknownProvider("gone")) {
                try await runner.run(path: "note.md", actionLine: line, provider: "gone")
            }
            await #expect(throws: ProviderResolutionError.noModel(provider: "from-env")) {
                try await runner.run(path: "note.md", actionLine: line, provider: "from-env")
            }
            await #expect(throws: ProviderKeyError.environmentVariableNotSet("STICKY_TEST_KEY")) {
                try await runner.run(path: "note.md", actionLine: line, provider: "from-env", model: "m")
            }
            await #expect(throws: AIActionError.notAnAIAction(line: 0)) {
                try await runner.run(path: "note.md", actionLine: 0, provider: "keyless")
            }
            await #expect(throws: NoteFileError.self) {
                try await runner.run(path: "missing.md", actionLine: 0, provider: "keyless")
            }
            #expect(try sandbox.text("note.md") == Self.noteText)

            let others = """
                ---
                spec_version: "0.2"
                ---
                @grok-pm draft the copy
                @ai
                @ai is waiting
                <!-- ai:result id=p1 status=pending provider=keyless at=2026-12-10T08:00:00-03:00 -->
                <!-- /ai:result -->

                """
            try sandbox.write("others.md", others)
            await #expect(throws: AIActionError.notAnAIAction(line: 0)) {
                try await runner.run(path: "others.md", actionLine: 0, provider: "keyless")
            }
            await #expect(throws: AIActionError.emptyInstruction(line: 1)) {
                try await runner.run(path: "others.md", actionLine: 1, provider: "keyless")
            }
            await #expect(throws: AIActionError.alreadyPending(id: "p1")) {
                try await runner.run(path: "others.md", actionLine: 2, provider: "keyless")
            }
            #expect(try sandbox.text("others.md") == others)

            let future = "---\nspec_version: \"1.0\"\n---\n@ai from the future\n"
            try sandbox.write("future.md", future)
            await #expect(throws: AIActionError.readOnlyNote(specVersion: "1.0")) {
                try await runner.run(path: "future.md", actionLine: 0, provider: "keyless")
            }
            #expect(try sandbox.text("future.md") == future)

            #expect(server.requests.isEmpty)
            #expect(try sandbox.files() == ["future.md", "note.md", "others.md", "sticky.config.yml"])
        }
    }

    // MARK: The note changes while the provider answers

    @Test func anEditMadeWhileTheProviderAnswersIsKeptAndTheBlockIsFoundById() async throws {
        let noteURL = Box<URL>()
        let server = try StubServer { _ in
            if let url = noteURL.value, let text = try? String(contentsOf: url, encoding: .utf8) {
                let edited = text.replacingOccurrences(of: "- [ ] Oat milk\n", with: "- [x] Oat milk\n- [ ] Tea\n")
                try? Data(edited.utf8).write(to: url)
            }
            return .answer("Done.")
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            noteURL.value = sandbox.url("note.md")

            let outcome = try await runner.run(path: "note.md", actionLine: Self.actionLine)

            let document = try sandbox.folder.read("note.md").document
            #expect(document.body.contains("- [x] Oat milk\n- [ ] Tea\n"))
            let action = try #require(document.actions.first)
            #expect(action.lineIndex == Self.actionLine + 1)
            #expect(action.result?.id == outcome.id)
            #expect(action.result?.status == .done)
            #expect(action.result?.content == "Done.\n")
            #expect(try sandbox.files() == ["note.md", "sticky.config.yml"])
        }
    }

    @Test func aBlockRemovedWhileTheProviderAnswersIsNotWrittenBack() async throws {
        let noteURL = Box<URL>()
        let server = try StubServer { _ in
            if let url = noteURL.value {
                try? Data("@ai summarize the open items\nI removed the block.\n".utf8).write(to: url)
            }
            return .answer("Done.")
        }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server)
            noteURL.value = sandbox.url("note.md")
            do {
                _ = try await runner.run(path: "note.md", actionLine: Self.actionLine)
                Issue.record("expected resultBlockGone")
            } catch let error as AIActionError {
                guard case .resultBlockGone = error else {
                    Issue.record("unexpected error \(error)")
                    return
                }
            }
            #expect(try sandbox.text("note.md") == "@ai summarize the open items\nI removed the block.\n")
            #expect(try sandbox.files() == ["note.md", "sticky.config.yml"])
        }
    }

    // MARK: Notes of other shapes

    @Test func aNoteWithoutFrontMatterGetsTheBlockAndNoFrontMatter() async throws {
        let server = try StubServer { _ in .answer("Hola.") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server, note: "# Plain\r\n\r\n/do translate the title to Spanish")
            let outcome = try await runner.run(path: "note.md", actionLine: 2)
            let marker =
                "<!-- ai:result id=\(outcome.id) status=done provider=stub model=stub-model at=\(Self.time) -->"
            #expect(
                try sandbox.text("note.md")
                    == "# Plain\r\n\r\n/do translate the title to Spanish\r\n\(marker)\r\nHola.\r\n<!-- /ai:result -->")
        }
    }

    @Test func twoActionsInOneNoteGetTwoDifferentValidIds() async throws {
        let server = try StubServer { _ in .answer("ok") }
        defer { server.stop() }
        try await Sandbox.run { sandbox in
            let runner = try Self.runner(sandbox, server, note: "@ai first task\n\n/do second task\n")
            let first = try await runner.run(path: "note.md", actionLine: 0)
            let second = try await runner.run(path: "note.md", actionLine: 5)

            #expect(first.id != second.id)
            #expect([first.id, second.id].allSatisfy { $0.wholeMatch(of: #/[A-Za-z0-9_-]{1,64}/#) != nil })
            let document = try sandbox.folder.read("note.md").document
            #expect(document.actions.map { $0.result?.id } == [first.id, second.id])
            #expect(document.actions.map { $0.result?.status } == [.done, .done])
        }
    }
}
