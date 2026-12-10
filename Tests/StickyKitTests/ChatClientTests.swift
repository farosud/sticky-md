import Foundation
import StickyKit
import Testing

@Suite struct ChatClientTests {
    private let messages = [
        ChatMessage(role: .system, content: "Be brief."), ChatMessage(role: .user, content: "Say \"hi\"\nplease"),
    ]

    @Test func postsAChatCompletionAndReturnsTheAnswer() async throws {
        let server = try StubServer { _ in .answer("Hi there.", model: "llama3.2:latest") }
        defer { server.stop() }
        let request = ChatRequest(baseURL: server.baseURL, apiKey: "sk-test-000", model: "llama3.2", messages: messages)

        let completion = try await OpenAICompatibleClient().complete(request)

        #expect(completion == ChatCompletion(content: "Hi there.", model: "llama3.2:latest"))
        let received = try #require(server.requests.first)
        #expect(server.requests.count == 1)
        #expect(received.method == "POST")
        #expect(received.path == "/v1/chat/completions")
        #expect(received.headers["authorization"] == "Bearer sk-test-000")
        #expect(received.headers["content-type"] == "application/json")
        let body = try #require(received.json)
        #expect(body["model"] as? String == "llama3.2")
        #expect(body["stream"] as? Bool == false)
        let sent = try #require(body["messages"] as? [[String: String]])
        #expect(
            sent == [["role": "system", "content": "Be brief."], ["role": "user", "content": "Say \"hi\"\nplease"]])
    }

    @Test func sendsNoAuthorizationHeaderWithoutAKeyAndAcceptsABaseURLWithATrailingSlash() async throws {
        let server = try StubServer { _ in .answer("ok") }
        defer { server.stop() }
        let base = URL(string: server.baseURL.absoluteString + "/")!

        _ = try await OpenAICompatibleClient().complete(ChatRequest(baseURL: base, model: "m", messages: messages))

        let received = try #require(server.requests.first)
        #expect(received.path == "/v1/chat/completions")
        #expect(received.headers["authorization"] == nil)
    }

    @Test func joinsTheTextPartsOfAStructuredAnswer() async throws {
        let server = try StubServer { _ in
            let parts: [[String: Any]] = [["type": "text", "text": "One. "], ["type": "text", "text": "Two."]]
            let object: [String: Any] = ["choices": [["message": ["role": "assistant", "content": parts]]]]
            return .init(body: try! JSONSerialization.data(withJSONObject: object))
        }
        defer { server.stop() }
        let completion = try await OpenAICompatibleClient().complete(
            ChatRequest(baseURL: server.baseURL, model: "m", messages: messages))
        #expect(completion == ChatCompletion(content: "One. Two.", model: nil))
    }

    @Test func reportsAnHTTPErrorWithTheServersMessageOnOneLine() async throws {
        let server = try StubServer { _ in .error(status: 404, message: "model 'nope'\n not found") }
        defer { server.stop() }
        await #expect(throws: ChatError.http(status: 404, message: "model 'nope' not found")) {
            try await OpenAICompatibleClient().complete(
                ChatRequest(baseURL: server.baseURL, model: "nope", messages: messages))
        }
        #expect(
            ChatError.http(status: 404, message: "model 'nope' not found").reason == "HTTP 404: model 'nope' not found")
    }

    @Test func redactsAKeyThatTheServerEchoesInItsError() async throws {
        let server = try StubServer { request in
            .error(status: 401, message: "Incorrect API key provided: \(request.headers["authorization"] ?? "")")
        }
        defer { server.stop() }
        let request = ChatRequest(baseURL: server.baseURL, apiKey: "sk-test-000", model: "m", messages: messages)
        do {
            _ = try await OpenAICompatibleClient().complete(request)
            Issue.record("expected an error")
        } catch {
            #expect(error as? ChatError == .http(status: 401, message: "Incorrect API key provided: Bearer [redacted]"))
            #expect(!String(describing: error).contains("sk-test-000"))
            let reason = (error as? ChatError)?.reason ?? ""
            #expect(!reason.contains("sk-test-000"))
        }
    }

    @Test func reportsAnErrorAnswerWithoutAJSONBody() async throws {
        let server = try StubServer { _ in .init(status: 502, body: Data("<html>Bad gateway</html>".utf8)) }
        defer { server.stop() }
        await #expect(throws: ChatError.http(status: 502, message: nil)) {
            try await OpenAICompatibleClient().complete(
                ChatRequest(baseURL: server.baseURL, model: "m", messages: messages))
        }
    }

    @Test func rejectsA2xxAnswerThatIsNotAChatCompletion() async throws {
        let server = try StubServer { _ in .init(body: Data("{\"object\":\"list\"}".utf8)) }
        defer { server.stop() }
        await #expect(throws: ChatError.invalidResponse) {
            try await OpenAICompatibleClient().complete(
                ChatRequest(baseURL: server.baseURL, model: "m", messages: messages))
        }
    }

    @Test func rejectsABlankAnswer() async throws {
        let server = try StubServer { _ in .answer(" \n") }
        defer { server.stop() }
        await #expect(throws: ChatError.emptyAnswer) {
            try await OpenAICompatibleClient().complete(
                ChatRequest(baseURL: server.baseURL, model: "m", messages: messages))
        }
    }

    @Test func timesOutWhenTheServerIsTooSlow() async throws {
        let server = try StubServer { _ in
            var response = StubServer.Response.answer("too late")
            response.delay = 3
            return response
        }
        defer { server.stop() }
        await #expect(throws: ChatError.timeout) {
            try await OpenAICompatibleClient(timeout: 0.3).complete(
                ChatRequest(baseURL: server.baseURL, model: "m", messages: messages))
        }
        #expect(ChatError.timeout.reason == "timeout")
    }

    @Test func reportsARefusedConnection() async throws {
        let base = URL(string: "http://127.0.0.1:\(try StubServer.closedPort())/v1")!
        await #expect(throws: ChatError.transport(.cannotConnectToHost)) {
            try await OpenAICompatibleClient().complete(ChatRequest(baseURL: base, model: "m", messages: messages))
        }
        #expect(ChatError.transport(.cannotConnectToHost).reason == "connection refused")
    }

    @Test func doesNotFollowARedirectSoTheKeyStaysWithTheConfiguredHost() async throws {
        let other = try StubServer { _ in .answer("from the other host") }
        defer { other.stop() }
        let location = other.baseURL.appendingPathComponent("chat/completions").absoluteString
        let server = try StubServer { _ in .init(status: 307, headers: ["Location": location]) }
        defer { server.stop() }

        await #expect(throws: ChatError.http(status: 307, message: nil)) {
            try await OpenAICompatibleClient().complete(
                ChatRequest(baseURL: server.baseURL, apiKey: "sk-test-000", model: "m", messages: messages))
        }
        #expect(server.requests.count == 1)
        #expect(other.requests.isEmpty)
    }
}

@Suite struct SecretStoreTests {
    private let base = URL(string: "http://127.0.0.1:1/v1")!

    @Test func readsTheKeyNamedByAPIKeyRefFromTheStore() throws {
        let provider = ProviderConfig(
            name: "openrouter", baseURL: base, apiKeyRef: SecretReference("keychain:openrouter"))
        let store = FakeSecretStore(["openrouter": "sk-test-000"])
        #expect(try provider.apiKey(from: store) == "sk-test-000")
        #expect(store.askedNames == ["openrouter"])
    }

    @Test func aProviderWithoutAKeyReferenceNeedsNoKeyAndNeverAsksTheStore() throws {
        let store = FakeSecretStore(["local": "sk-test-000"])
        #expect(try ProviderConfig(name: "local", baseURL: base).apiKey(from: store) == nil)
        #expect(store.askedNames.isEmpty)
    }

    @Test func aMissingOrEmptySecretIsATypedError() {
        let provider = ProviderConfig(
            name: "openrouter", baseURL: base, apiKeyRef: SecretReference("keychain:openrouter"))
        #expect(throws: ProviderKeyError.secretNotFound(name: "openrouter")) {
            try provider.apiKey(from: FakeSecretStore())
        }
        #expect(throws: ProviderKeyError.secretNotFound(name: "openrouter")) {
            try provider.apiKey(from: FakeSecretStore(["openrouter": ""]))
        }
        #expect(throws: FakeSecretStore.Failure.self) { try provider.apiKey(from: FakeSecretStore(fails: true)) }
    }

    @Test func readsAPIKeyEnvOnlyFromTheEnvironmentItIsGiven() throws {
        let provider = ProviderConfig(name: "gemini", baseURL: base, apiKeyEnv: "STICKY_TEST_KEY")
        #expect(
            try provider.apiKey(from: FakeSecretStore(), environment: ["STICKY_TEST_KEY": "sk-test-000"])
                == "sk-test-000")
        #expect(throws: ProviderKeyError.environmentVariableNotSet("STICKY_TEST_KEY")) {
            try provider.apiKey(from: FakeSecretStore())
        }
    }
}
