import Foundation
import StickyKit

/// A temp notes folder for one test.
struct Sandbox {
    let root: URL
    let folder: NotesFolder

    /// Runs `body` with a fresh notes folder and deletes it afterwards.
    static func run(trashPath: String = ".trash", _ body: (Sandbox) async throws -> Void) async throws {
        // The real path, so paths never differ by the /var -> /private/var link.
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("stickykit-folder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(Sandbox(root: root, folder: try NotesFolder(root: root, trashPath: trashPath)))
    }

    func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    /// Writes a file in place (not atomically), creating its folders.
    func write(_ path: String, _ data: Data) throws {
        try FileManager.default.createDirectory(
            at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url(path))
    }

    func write(_ path: String, _ text: String) throws { try write(path, Data(text.utf8)) }

    func data(_ path: String) throws -> Data { try Data(contentsOf: url(path)) }

    func text(_ path: String) throws -> String { String(decoding: try data(path), as: UTF8.self) }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: url(path).path) }

    /// Every file under the folder, hidden ones too, as sorted relative paths.
    func files() throws -> [String] {
        let all = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        return all.filter { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url(path).path, isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }.sorted()
    }
}

/// A small valid note with the given id.
func note(id: String, title: String = "A note", extra: String = "") -> String {
    "---\nspec_version: \"0.2\"\nid: \"\(id)\"\ntitle: \"\(title)\"\n\(extra)---\n\nBody of \(id).\n"
}
