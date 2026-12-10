import Foundation

/// How a run of an `@ai` or `/do` line ended. The same facts are in the note's result block.
public struct AIActionOutcome: Sendable, Equatable {
    /// The action id of the result block.
    public let id: String
    /// `.done` or `.failed`.
    public let status: ActionStatus
    /// The name of the provider that was called.
    public let provider: String
    /// The model id that was asked for.
    public let model: String
    /// The reason written in the block when the run failed.
    public let error: String?
}

/// Why an action could not be run or its result could not be written.
///
/// Thrown before the provider is called, the note is untouched. A provider that fails is not an error here: it
/// gives a `.failed` outcome and a `status=failed` block. `run` also throws `ProviderResolutionError`,
/// `ProviderKeyError`, `ResultBlockError`, `NoteFileError` and whatever the secret store throws.
public enum AIActionError: Error, Sendable, Equatable {
    /// The body line is not an `@ai` or `/do` action line (plain text, an inert line, or an `@agent` line).
    case notAnAIAction(line: Int)
    /// The action line has no instruction after `@ai` or `/do`.
    case emptyInstruction(line: Int)
    /// The action's block is `pending`: a run is under way (or was cut short) and must end first.
    case alreadyPending(id: String)
    /// The note's `spec_version` has a major version this library does not know, so the note is read-only.
    case readOnlyNote(specVersion: String)
    /// The note changed on disk between reading and saving; this writer's version is the conflict copy at `path`.
    case conflict(path: String)
    /// The pending block was removed or finished by someone else while the provider was answering.
    case resultBlockGone(id: String)
}

/// Runs `@ai` and `/do` lines: picks the provider, writes the pending block, calls the endpoint and writes the
/// answer (or the failure) into the block.
///
/// The key is read from the secret store for one call and is never written, logged or kept.
public struct AIActionRunner: Sendable {
    /// The notes folder the actions live in.
    public let folder: NotesFolder
    /// The folder config the providers come from.
    public let config: FolderConfig
    let secrets: any SecretStore
    let client: OpenAICompatibleClient
    let environment: [String: String]
    let timeZone: TimeZone
    let now: @Sendable () -> Date

    /// Creates a runner for one notes folder.
    ///
    /// `environment` is where `api_key_env` is looked up; it is empty unless a headless tool passes its own.
    /// `timeZone` and `now` give the `at` and `updated` timestamps.
    public init(
        folder: NotesFolder, config: FolderConfig, secrets: any SecretStore,
        client: OpenAICompatibleClient = OpenAICompatibleClient(), environment: [String: String] = [:],
        timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.folder = folder
        self.config = config
        self.secrets = secrets
        self.client = client
        self.environment = environment
        self.timeZone = timeZone
        self.now = now
    }

    /// Runs the action on body line `actionLine` of the note at `path` and writes its result block.
    ///
    /// Dispatch: a new block with a new id goes right below the line, or the line's existing block is replaced
    /// and keeps its id (a re-run), with `status=pending`. Finish: the note is read again, the block is found by
    /// id and becomes `done` with the answer or `failed` with a reason (`timeout` when the call timed out). Both
    /// writes set `updated` when the note has front matter and follow the conflict rule of `NotesFolder.save`.
    public func run(
        path: String, actionLine: Int, provider: String? = nil, model: String? = nil
    ) async throws -> AIActionOutcome {
        let file = try folder.read(path)
        var document = file.document
        try Self.checkWritable(document)
        guard let action = document.actions.first(where: { $0.lineIndex == actionLine }), action.kind == .ai else {
            throw AIActionError.notAnAIAction(line: actionLine)
        }
        guard !action.instruction.isEmpty else { throw AIActionError.emptyInstruction(line: actionLine) }
        let resolved = try config.resolve(provider: provider, model: model, note: document.frontMatter.ai)
        let key = try resolved.provider.apiKey(from: secrets, environment: environment)
        let messages = Self.messages(for: action, in: document)

        var result = ActionResult(
            id: "", status: .pending, runner: .provider(resolved.provider.name), model: resolved.model,
            at: timestamp())
        if let block = action.result {
            guard block.status != .pending else { throw AIActionError.alreadyPending(id: block.id ?? "") }
            guard let id = block.id else { throw ResultBlockError.invalidAttribute(key: "id") }
            result.id = id
            try document.replaceResult(result)
        } else {
            repeat { result.id = Self.newID(at: now()) } while document.resultBlock(id: result.id) != nil
            try document.insertResult(result, belowActionAt: actionLine)
        }
        try save(document, to: path, ifHash: file.hash, at: result.at)

        do {
            let completion = try await client.complete(
                ChatRequest(baseURL: resolved.provider.baseURL, apiKey: key, model: resolved.model, messages: messages))
            let answer = completion.content.trimmingCharacters(in: .whitespacesAndNewlines)
            result.status = .done
            result.content = OpenAICompatibleClient.redact(answer, secret: key)
        } catch {
            let reason = (error as? ChatError)?.reason ?? "unknown error"
            result.status = .failed
            result.error = ActionResult.safeError(OpenAICompatibleClient.redact(reason, secret: key))
        }
        result.at = timestamp()

        let fresh = try folder.read(path)
        var finished = fresh.document
        guard finished.resultBlock(id: result.id)?.status == .pending else {
            throw AIActionError.resultBlockGone(id: result.id)
        }
        try finished.replaceResult(result)
        try save(finished, to: path, ifHash: fresh.hash, at: result.at)
        return AIActionOutcome(
            id: result.id, status: result.status, provider: resolved.provider.name, model: resolved.model,
            error: result.error)
    }

    /// The messages sent for an action: what the assistant is, then the note and the instruction.
    static func messages(for action: ActionLine, in document: NoteDocument) -> [ChatMessage] {
        let system = """
            You are the assistant built into a sticky notes app. The user wrote an instruction on one line of a \
            note. Reply with only the result, in plain Markdown, with no preamble. Keep it short unless the \
            instruction asks for more.
            """
        var user = ""
        if let title = document.frontMatter.title, !title.isEmpty { user += "Note title: \(title)\n\n" }
        user += "Note:\n\(document.body)\n\nInstruction: \(action.instruction)"
        return [ChatMessage(role: .system, content: system), ChatMessage(role: .user, content: user)]
    }

    /// A new action id: a ULID (time, then random), so ids sort by dispatch time.
    static func newID(at date: Date) -> String {
        let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var time = UInt64(max(0, date.timeIntervalSince1970 * 1000))
        var characters: [Character] = []
        for _ in 0..<10 {
            characters.append(alphabet[Int(time & 31)])
            time >>= 5
        }
        characters.reverse()
        for _ in 0..<16 { characters.append(alphabet[Int.random(in: 0..<32)]) }
        return String(characters)
    }

    private func timestamp() -> String {
        NotesFolder.timestamp(now(), in: timeZone)
    }

    /// Saves a changed note, with `updated` set when it has front matter. A conflict is an error.
    private func save(_ document: NoteDocument, to path: String, ifHash hash: ContentHash, at time: String) throws {
        var document = document
        if document.hasFrontMatter { document.set("updated", to: .string(time)) }
        if case .conflict(let copy) = try folder.save(document, to: path, ifHash: hash, now: now()) {
            throw AIActionError.conflict(path: copy)
        }
    }

    /// Throws when the note's major spec version is not the one this library writes (spec 2.6).
    private static func checkWritable(_ document: NoteDocument) throws {
        guard let version = document.frontMatter.specVersion else { return }
        let major = version.split(separator: ".", omittingEmptySubsequences: false).first
        guard major == StickyKit.specVersion.split(separator: ".").first else {
            throw AIActionError.readOnlyNote(specVersion: version)
        }
    }
}
