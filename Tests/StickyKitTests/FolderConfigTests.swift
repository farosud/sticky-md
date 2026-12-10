import Foundation
import StickyKit
import Testing

@Suite struct FolderConfigTests {
    private func specConfig(_ path: String) throws -> FolderConfig {
        FolderConfig(contents: String(decoding: try SpecFixture.data(path), as: UTF8.self))
    }

    @Test func readsEveryProviderOfTheSpecsFullConfig() throws {
        let config = try specConfig("valid/config-full.yml")
        #expect(config.problems.isEmpty)
        #expect(config.specVersion == "0.2")
        #expect(config.defaultProvider == "local")
        #expect(config.providers.map(\.name) == ["local", "lmstudio", "openrouter", "gemini"])
        #expect(config.providers.allSatisfy { $0.type == .openAICompatible })

        let local = try #require(config.provider(named: "local"))
        #expect(local.baseURL.absoluteString == "http://localhost:11434/v1")
        #expect(local.model == "llama3.2")
        #expect(local.apiKeyRef == nil)
        #expect(local.apiKeyEnv == nil)

        let openrouter = try #require(config.provider(named: "openrouter"))
        #expect(openrouter.baseURL.absoluteString == "https://openrouter.ai/api/v1")
        #expect(openrouter.apiKeyRef?.name == "openrouter")
        #expect(openrouter.apiKeyRef?.text == "keychain:openrouter")
        #expect(openrouter.model == "openai/gpt-4o-mini")

        let gemini = try #require(config.provider(named: "gemini"))
        #expect(gemini.apiKeyEnv == "GEMINI_API_KEY")
        #expect(gemini.apiKeyRef == nil)
    }

    @Test func readsTheMinimalConfigWithItsLeadingComment() throws {
        let config = try specConfig("valid/config-minimal.yml")
        #expect(config.problems.isEmpty)
        #expect(config.providers.map(\.name) == ["local"])
        #expect(try config.resolve() == ResolvedProvider(provider: config.providers[0], model: "llama3.2"))
    }

    @Test func skipsAProviderWithAnUnknownOrReservedTypeAndKeepsTheOthers() throws {
        let text = """
            default_provider: "local"
            providers:
              - name: "claude"
                type: "anthropic"
                base_url: "https://api.anthropic.com"
              - name: "local"
                type: "openai-compatible"
                base_url: "http://localhost:11434/v1"
              - name: "mystery"
                type: "my-custom-llm"
                base_url: "http://localhost:9999/v1"
            """
        let config = FolderConfig(contents: text)
        #expect(config.providers.map(\.name) == ["local"])
        #expect(
            config.problems == [
                .skippedProvider(index: 0, .unknownType("anthropic")),
                .skippedProvider(index: 2, .unknownType("my-custom-llm")),
            ])
        #expect(try specConfig("invalid/config-reserved-provider-type.yml").providers.isEmpty)
        #expect(try specConfig("invalid/config-unknown-provider-type.yml").providers.isEmpty)
    }

    @Test func refusesAProviderThatHoldsAKeyAndNeverKeepsItsValue() throws {
        let config = try specConfig("invalid/config-key-in-file.yml")
        #expect(config.providers.isEmpty)
        #expect(config.problems == [.skippedProvider(index: 0, .secretField("api_key"))])
        #expect(!String(describing: config).contains("sk-test-000"))
    }

    @Test func refusesAnAPIKeyRefThatIsNotAKeychainReference() {
        let text = """
            providers:
              - name: "openrouter"
                type: "openai-compatible"
                base_url: "https://openrouter.ai/api/v1"
                api_key_ref: "sk-test-000"
            token: "sk-test-000"
            """
        let config = FolderConfig(contents: text)
        #expect(config.providers.isEmpty)
        #expect(config.problems == [.secretField("token"), .skippedProvider(index: 0, .invalidAPIKeyRef)])
        #expect(!String(describing: config).contains("sk-test-000"))
        #expect(SecretReference("keychain:open.router_1-x")?.name == "open.router_1-x")
        #expect(SecretReference("keychain:") == nil)
        #expect(SecretReference("keychain:has space") == nil)
        #expect(SecretReference("env:OPENROUTER") == nil)
    }

    @Test(arguments: [
        ("{ type: openai-compatible, base_url: \"http://localhost:1/v1\" }", ProviderProblem.missingField("name")),
        ("{ name: local, base_url: \"http://localhost:1/v1\" }", .missingField("type")),
        ("{ name: local, type: openai-compatible }", .missingField("base_url")),
        ("{ name: Local, type: openai-compatible, base_url: \"http://localhost:1/v1\" }", .invalidName),
        ("{ name: ai, type: openai-compatible, base_url: \"http://localhost:1/v1\" }", .reservedName),
        ("{ name: local, type: openai-compatible, base_url: \"ftp://localhost/v1\" }", .invalidBaseURL),
        ("{ name: local, type: openai-compatible, base_url: \"http://local host/v1\" }", .invalidBaseURL),
        ("{ name: local, type: openai-compatible, base_url: \"http://localhost:1/v1\", model: \"\" }", .invalidModel),
        ("{ name: local, type: openai-compatible, base_url: \"http://localhost:1/v1\", model: 4 }", .invalidModel),
        (
            "{ name: local, type: openai-compatible, base_url: \"http://localhost:1/v1\", api_key_env: \"MY KEY\" }",
            .invalidAPIKeyEnv
        ),
        ("just-a-string", .notAMap),
    ])
    func skipsAnInvalidProvider(entry: String, problem: ProviderProblem) {
        let config = FolderConfig(contents: "providers:\n  - \(entry)\n")
        #expect(config.providers.isEmpty)
        #expect(config.problems == [.skippedProvider(index: 0, problem)])
    }

    @Test func theFirstOfTwoProvidersWithOneNameWins() {
        let text = """
            providers:
              - { name: local, type: openai-compatible, base_url: "http://localhost:1/v1" }
              - { name: local, type: openai-compatible, base_url: "http://localhost:2/v1" }
            """
        let config = FolderConfig(contents: text)
        #expect(config.providers.map(\.baseURL.absoluteString) == ["http://localhost:1/v1"])
        #expect(config.problems == [.skippedProvider(index: 1, .duplicateName("local"))])
    }

    @Test func reportsBrokenTopLevelContentAndStillReadsTheRest() {
        let text = """
            ---
            spec_version: 0.2
            this line is not yaml
            default_provider: "gone"
            providers:
              - { name: local, type: openai-compatible, base_url: "http://localhost:1/v1" }
            """
        let config = FolderConfig(contents: "\u{FEFF}" + text.replacingOccurrences(of: "\n", with: "\r\n"))
        #expect(config.providers.map(\.name) == ["local"])
        #expect(config.specVersion == nil)
        #expect(
            config.problems == [.malformedLine(3), .invalidField("spec_version"), .unknownDefaultProvider("gone")])

        let empty = FolderConfig(contents: "")
        #expect(empty.providers.isEmpty)
        #expect(empty.problems.isEmpty)
        #expect(FolderConfig(contents: "providers: nope\n").problems == [.invalidField("providers")])
    }

    @Test func resolvesProviderAndModelFromArgumentThenNoteThenConfig() throws {
        let config = try specConfig("valid/config-full.yml")
        let note = AIOverride(provider: "openrouter", model: "note/model")

        let fromConfig = try config.resolve()
        #expect(fromConfig.provider.name == "local")
        #expect(fromConfig.model == "llama3.2")

        let fromNote = try config.resolve(note: note)
        #expect(fromNote.provider.name == "openrouter")
        #expect(fromNote.model == "note/model")

        let fromArguments = try config.resolve(provider: "gemini", model: "argument/model", note: note)
        #expect(fromArguments.provider.name == "gemini")
        #expect(fromArguments.model == "argument/model")

        let providerOnly = try config.resolve(note: AIOverride(provider: "lmstudio", model: nil))
        #expect(providerOnly.model == "qwen2.5-7b-instruct")
    }

    @Test func failsToResolveWithATypedError() {
        let bare = FolderConfig(
            providers: [ProviderConfig(name: "local", baseURL: URL(string: "http://localhost:1/v1")!)])
        #expect(throws: ProviderResolutionError.noProvider) { try bare.resolve() }
        #expect(throws: ProviderResolutionError.unknownProvider("gone")) { try bare.resolve(provider: "gone") }
        #expect(throws: ProviderResolutionError.noModel(provider: "local")) { try bare.resolve(provider: "local") }
        #expect(throws: ProviderResolutionError.noProvider) { try FolderConfig(contents: "").resolve() }
    }

    @Test func stickyConfigYmlWinsOverDotStickyYml() async throws {
        try await Sandbox.run { sandbox in
            #expect(try FolderConfig.load(from: sandbox.root) == nil)

            let entry = "type: openai-compatible, base_url: \"http://localhost:1/v1\""
            try sandbox.write(".sticky.yml", "providers:\n  - { name: hidden, \(entry) }\n")
            #expect(try FolderConfig.load(from: sandbox.root)?.providers.map(\.name) == ["hidden"])

            try sandbox.write("sticky.config.yml", "providers:\n  - { name: main, \(entry) }\n")
            #expect(try FolderConfig.load(from: sandbox.root)?.providers.map(\.name) == ["main"])

            try sandbox.write("sticky.config.yml", Data([0xFF, 0xFE, 0x00]))
            #expect(throws: FolderConfigError.self) { try FolderConfig.load(from: sandbox.root) }
        }
    }
}
