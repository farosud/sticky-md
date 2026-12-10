import Foundation

/// One message of a chat completion request.
public struct ChatMessage: Sendable, Equatable {
    /// Who the message is from.
    public enum Role: String, Sendable, Equatable {
        case system, user, assistant
    }

    public var role: Role
    public var content: String

    /// Creates a message.
    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

/// One call to an OpenAI-compatible chat completions endpoint.
public struct ChatRequest: Sendable {
    /// The provider's base URL; `chat/completions` is added to it.
    public var baseURL: URL
    /// Sent as `Authorization: Bearer <key>`; nil sends no such header (local servers).
    public var apiKey: String?
    public var model: String
    public var messages: [ChatMessage]

    /// Creates a request.
    public init(baseURL: URL, apiKey: String? = nil, model: String, messages: [ChatMessage]) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.messages = messages
    }
}

/// The answer of a chat completion call.
public struct ChatCompletion: Sendable, Equatable {
    /// The assistant's text.
    public let content: String
    /// The model id the server reports, when it reports one.
    public let model: String?

    /// Creates a completion.
    public init(content: String, model: String?) {
        self.content = content
        self.model = model
    }
}

/// A failed chat completion call. No case ever carries the API key: server messages are redacted.
public enum ChatError: Error, Sendable, Equatable {
    /// The call took longer than the client's timeout.
    case timeout
    /// The call was cancelled.
    case cancelled
    /// The request did not reach the server or the connection broke.
    case transport(URLError.Code)
    /// The server answered with a status outside 200...299; `message` is its error text, when it sent one.
    case http(status: Int, message: String?)
    /// A 2xx answer that is not a chat completion.
    case invalidResponse
    /// A chat completion with no text in it.
    case emptyAnswer

    /// A short reason for the `error` attribute of a result marker. A timeout is exactly `timeout`.
    public var reason: String {
        switch self {
        case .timeout: return "timeout"
        case .cancelled: return "cancelled"
        case .transport(.cannotConnectToHost): return "connection refused"
        case .transport(.cannotFindHost), .transport(.dnsLookupFailed): return "host not found"
        case .transport(.notConnectedToInternet): return "offline"
        case .transport(.networkConnectionLost): return "connection lost"
        case .transport(.secureConnectionFailed), .transport(.serverCertificateUntrusted),
            .transport(.serverCertificateHasBadDate), .transport(.serverCertificateNotYetValid),
            .transport(.serverCertificateHasUnknownRoot):
            return "secure connection failed"
        case .transport(let code): return "network error \(code.rawValue)"
        case .http(let status, let message?): return "HTTP \(status): \(message)"
        case .http(let status, nil): return "HTTP \(status)"
        case .invalidResponse: return "invalid response"
        case .emptyAnswer: return "empty answer"
        }
    }
}

/// A client for any server that speaks the OpenAI chat completions API (Ollama, LM Studio, OpenRouter...).
///
/// Each call uses its own ephemeral `URLSession`: no cache, no cookies, no stored credentials. Redirects are not
/// followed, so the key is only ever sent to the configured host. Nothing is logged.
public struct OpenAICompatibleClient: Sendable {
    /// How long one call may take in total, in seconds.
    public let timeout: TimeInterval

    /// Creates a client.
    public init(timeout: TimeInterval = 120) {
        self.timeout = timeout
    }

    /// Sends the messages and returns the assistant's answer. Throws `ChatError`.
    public func complete(_ request: ChatRequest) async throws -> ChatCompletion {
        var urlRequest = URLRequest(url: request.baseURL.appendingPathComponent("chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = request.apiKey, !key.isEmpty {
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": request.model,
            "messages": request.messages.map { ["role": $0.role.rawValue, "content": $0.content] },
            "stream": false,
        ]
        urlRequest.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw ChatError.timeout
            case .cancelled: throw ChatError.cancelled
            default: throw ChatError.transport(error.code)
            }
        } catch is CancellationError {
            throw ChatError.cancelled
        } catch {
            throw ChatError.transport(.unknown)
        }
        guard let http = response as? HTTPURLResponse else { throw ChatError.invalidResponse }
        let json = try? JSONSerialization.jsonObject(with: data)
        guard (200...299).contains(http.statusCode) else {
            let message = Self.errorMessage(json).map { Self.redact($0, secret: request.apiKey) }
            throw ChatError.http(status: http.statusCode, message: message)
        }
        guard let object = json as? [String: Any], let choices = object["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any]
        else { throw ChatError.invalidResponse }
        let content = Self.text(message["content"])
        guard !content.allSatisfy(\.isWhitespace) else { throw ChatError.emptyAnswer }
        return ChatCompletion(content: content, model: object["model"] as? String)
    }

    /// The text of a message's `content`: a string, or a list of parts of which the text parts are joined.
    private static func text(_ content: Any?) -> String {
        if let text = content as? String { return text }
        guard let parts = content as? [[String: Any]] else { return "" }
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    /// The error text of a failed answer: `{"error": {"message": "..."}}` or `{"error": "..."}`, on one line and
    /// at most 200 characters.
    private static func errorMessage(_ json: Any?) -> String? {
        guard let object = json as? [String: Any] else { return nil }
        let raw = ((object["error"] as? [String: Any])?["message"] as? String) ?? (object["error"] as? String)
        guard let raw else { return nil }
        let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : String(line.prefix(200))
    }

    /// `text` without the secret: some servers echo the key they were sent in their error message.
    static func redact(_ text: String, secret: String?) -> String {
        guard let secret, !secret.isEmpty else { return text }
        return text.replacingOccurrences(of: secret, with: "[redacted]")
    }
}

/// Refuses HTTP redirects, so a request (and its `Authorization` header) never goes to another host.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
