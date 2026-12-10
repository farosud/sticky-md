import Foundation
import StickyKit

/// A tiny HTTP/1.1 server on 127.0.0.1 with a port picked by the system. It answers every request with what the
/// handler returns and records what it received, so tests never touch the real network.
final class StubServer: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        /// Header names are lowercased.
        let headers: [String: String]
        let body: Data

        var json: [String: Any]? { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] }
    }

    struct Response: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
        /// Seconds to wait before answering.
        var delay: TimeInterval = 0

        /// A chat completion with this answer.
        static func answer(_ content: String, model: String = "stub-model") -> Response {
            let object: [String: Any] = [
                "id": "chatcmpl-stub", "object": "chat.completion", "model": model,
                "choices": [
                    ["index": 0, "message": ["role": "assistant", "content": content], "finish_reason": "stop"]
                ],
            ]
            return Response(body: try! JSONSerialization.data(withJSONObject: object))
        }

        /// An OpenAI-style error answer.
        static func error(status: Int, message: String) -> Response {
            let object: [String: Any] = ["error": ["message": message, "type": "stub_error"]]
            return Response(status: status, body: try! JSONSerialization.data(withJSONObject: object))
        }
    }

    enum StubError: Error {
        case socket(Int32)
    }

    let port: UInt16
    private let listener: Int32
    private let handler: @Sendable (Request) -> Response
    private let lock = NSLock()
    private var received: [Request] = []
    private var stopped = false
    private let closed = DispatchSemaphore(value: 0)

    /// The provider base URL of this server.
    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)/v1")! }

    /// Every request received so far, in order.
    var requests: [Request] { lock.withLock { received } }

    init(_ handler: @escaping @Sendable (Request) -> Response) throws {
        self.handler = handler
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        self.listener = listener
        guard listener >= 0 else { throw StubError.socket(errno) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                bind(listener, raw, length) == 0 && listen(listener, 16) == 0
                    && getsockname(listener, raw, &length) == 0
            }
        }
        guard bound else {
            let code = errno
            close(listener)
            throw StubError.socket(code)
        }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            // Only this thread uses and closes the listener, so its descriptor number is never reused under it.
            while !isStopped {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { continue }
                if isStopped {
                    close(client)
                } else {
                    Thread.detachNewThread { self.serve(client) }
                }
            }
            close(listener)
            closed.signal()
        }
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    /// Stops the server. When this returns the port is closed and nothing more is accepted.
    func stop() {
        let wasStopped = lock.withLock {
            let before = stopped
            stopped = true
            return before
        }
        guard !wasStopped else { return }
        // Wake the accept loop with one last connection, then wait until it has closed the listener.
        let waker = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                connect(waker, raw, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        closed.wait()
        close(waker)
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard let request = Self.readRequest(client) else { return }
        lock.withLock { received.append(request) }
        let response = handler(request)
        if response.delay > 0 { Thread.sleep(forTimeInterval: response.delay) }
        var head = "HTTP/1.1 \(response.status) Stub\r\n"
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        var bytes = Array(head.utf8) + Array(response.body)
        while !bytes.isEmpty {
            let sent = send(client, bytes, bytes.count, 0)
            guard sent > 0 else { return }
            bytes.removeFirst(sent)
        }
    }

    private static func readRequest(_ client: Int32) -> Request? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        let separator = Data("\r\n\r\n".utf8)
        var headEnd: Data.Index?
        while headEnd == nil {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            data.append(contentsOf: buffer[0..<count])
            headEnd = data.range(of: separator)?.lowerBound
        }
        guard let headEnd else { return nil }
        let lines = String(decoding: data[..<headEnd], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
        }
        var body = Data(data[(headEnd + separator.count)...])
        let length = Int(headers["content-length"] ?? "") ?? 0
        while body.count < length {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            body.append(contentsOf: buffer[0..<count])
        }
        return Request(method: String(start[0]), path: String(start[1]), headers: headers, body: body)
    }
}

/// A base URL on this machine that refuses connections at once: port 1 is privileged and nothing listens on it.
let refusingBaseURL = URL(string: "http://127.0.0.1:1/v1")!

/// A secret store backed by a dictionary, and a record of the names that were asked for.
final class FakeSecretStore: SecretStore, @unchecked Sendable {
    struct Failure: Error {}

    private let secrets: [String: String]
    private let fails: Bool
    private let lock = NSLock()
    private var asked: [String] = []

    init(_ secrets: [String: String] = [:], fails: Bool = false) {
        self.secrets = secrets
        self.fails = fails
    }

    var askedNames: [String] { lock.withLock { asked } }

    func secret(named name: String) throws -> String? {
        lock.withLock { asked.append(name) }
        if fails { throw Failure() }
        return secrets[name]
    }
}
