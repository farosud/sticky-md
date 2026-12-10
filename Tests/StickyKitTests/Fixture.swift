import Foundation
import StickyKit

/// Access to the byte-exact note files under `Fixtures/`.
enum Fixture {
    static var directory: URL {
        Bundle.module.resourceURL!.appendingPathComponent("Fixtures")
    }

    /// The names of every fixture note, sorted.
    static var names: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".md") }.sorted()
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func text(_ name: String) throws -> String {
        String(decoding: try data(name), as: UTF8.self)
    }

    static func document(_ name: String) throws -> NoteDocument {
        try NoteDocument(contentsOf: directory.appendingPathComponent(name))
    }
}

/// Access to the spec's own fixtures under `spec/fixtures/`, read from the checkout the tests were built from.
enum SpecFixture {
    static func data(_ path: String, file: String = #filePath) throws -> Data {
        let root = URL(fileURLWithPath: file).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("spec/fixtures").appendingPathComponent(path))
    }
}

/// Splits text into lines that keep their terminators, so a line-by-line diff also sees line-ending changes.
func rawLines(_ text: String) -> [String] {
    var lines: [String] = []
    var current = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        current.append(scalar)
        if scalar == "\n" {
            lines.append(String(current))
            current = String.UnicodeScalarView()
        }
    }
    if !current.isEmpty { lines.append(String(current)) }
    return lines
}

/// The indexes where two line arrays of the same length differ, comparing bytes.
func changedLines(_ before: [String], _ after: [String]) -> [Int] {
    precondition(before.count == after.count, "use this only when no line was added or removed")
    return before.indices.filter { Array(before[$0].utf8) != Array(after[$0].utf8) }
}

/// `lines` with the lines in `range` replaced by `replacement`.
func splice(_ lines: [String], replacing range: Range<Int>, with replacement: [String] = []) -> [String] {
    var result = lines
    result.replaceSubrange(range, with: replacement)
    return result
}
