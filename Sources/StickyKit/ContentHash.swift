import CryptoKit
import Foundation

/// The content hash of a note file: SHA-256 of its bytes, written `sha256:<64 hex digits>`.
public struct ContentHash: Sendable, Hashable, CustomStringConvertible {
    /// The hash in its written form, `sha256:<64 lowercase hex digits>`.
    public let text: String

    /// Hashes the bytes of a file.
    public init(data: Data) {
        text = "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Reads a written hash, such as the `if_hash` of an MCP call. Nil unless it is `sha256:` and 64 hex digits.
    public init?(text: String) {
        let prefix = "sha256:"
        guard text.hasPrefix(prefix) else { return nil }
        let digits = text.dropFirst(prefix.count).unicodeScalars
        guard digits.count == 64, digits.allSatisfy({ $0.isASCII && $0.properties.isASCIIHexDigit }) else { return nil }
        self.text = text.lowercased()
    }

    /// The written form, same as `text`.
    public var description: String { text }
}
