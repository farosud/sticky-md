import Foundation
import StickyKit
import Testing

@Suite struct FileTests {
    /// Runs `body` with a fresh folder and deletes it afterwards.
    private func withTemporaryFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stickykit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func contents(of folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    @Test func writeCreatesTheFileAndLeavesNoTempFiles() throws {
        try withTemporaryFolder { folder in
            let target = folder.appendingPathComponent("note.md")
            var document = try Fixture.document("spec-0.1-sample.md")
            document.set("color", to: "#FFEB3B")
            try document.write(to: target)
            #expect(try Data(contentsOf: target) == Data(document.serialized().utf8))
            #expect(try contents(of: folder) == ["note.md"])
        }
    }

    @Test func writeReplacesAnExistingFileAndKeepsItsPermissions() throws {
        try withTemporaryFolder { folder in
            let target = folder.appendingPathComponent("note.md")
            try Data("old contents that are longer than the new ones\n".utf8).write(to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)

            try NoteDocument(contents: "new\n").write(to: target)

            #expect(try Data(contentsOf: target) == Data("new\n".utf8))
            #expect(try contents(of: folder) == ["note.md"])
            let permissions = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions]
            #expect(permissions as? Int == 0o600)
        }
    }

    @Test func aFailedWriteThrowsAndLeavesNothingBehind() throws {
        try withTemporaryFolder { folder in
            let existing = folder.appendingPathComponent("note.md")
            try Data("keep me\n".utf8).write(to: existing)

            let missingFolder = folder.appendingPathComponent("missing/note.md")
            #expect(throws: NoteFileError.self) { try NoteDocument(contents: "x").write(to: missingFolder) }

            let isADirectory = folder.appendingPathComponent("folder.md")
            try FileManager.default.createDirectory(at: isADirectory, withIntermediateDirectories: false)
            try Data("inside".utf8).write(to: isADirectory.appendingPathComponent("child"))
            #expect(throws: NoteFileError.self) { try NoteDocument(contents: "x").write(to: isADirectory) }

            #expect(try contents(of: folder) == ["folder.md", "note.md"])
            #expect(try Data(contentsOf: existing) == Data("keep me\n".utf8))
        }
    }

    @Test func loadEditWriteLoadKeepsTheEditAndEverythingElse() throws {
        try withTemporaryFolder { folder in
            let target = folder.appendingPathComponent("crlf.md")
            try Fixture.data("crlf.md").write(to: target)

            var document = try NoteDocument(contentsOf: target)
            document.set("updated", to: "2026-12-11T08:00:00-03:00")
            try document.write(to: target)

            let reloaded = try NoteDocument(contentsOf: target)
            #expect(reloaded.frontMatter.updated == "2026-12-11T08:00:00-03:00")
            let before = rawLines(try Fixture.text("crlf.md"))
            let after = rawLines(String(decoding: try Data(contentsOf: target), as: UTF8.self))
            #expect(changedLines(before, after) == [5])
            #expect(after[5] == "updated: \"2026-12-11T08:00:00-03:00\"\r\n")
        }
    }

    @Test func readingAMissingFileThrowsReadFailed() throws {
        try withTemporaryFolder { folder in
            let missing = folder.appendingPathComponent("nope.md")
            #expect {
                try NoteDocument(contentsOf: missing)
            } throws: { error in
                if case NoteFileError.readFailed(let url, _) = error { return url == missing }
                return false
            }
        }
    }

    @Test func readingAFileThatIsNotUTF8ThrowsInsteadOfDroppingBytes() throws {
        try withTemporaryFolder { folder in
            let target = folder.appendingPathComponent("latin1.md")
            try Data([0x63, 0x61, 0x66, 0xE9, 0x0A]).write(to: target)
            #expect {
                try NoteDocument(contentsOf: target)
            } throws: { error in
                if case NoteFileError.notUTF8(let url) = error { return url == target }
                return false
            }
        }
    }
}
