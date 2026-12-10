import Foundation
import StickyKit
import Testing

@Suite struct TrashTests {
    /// 2026-12-09 22:00:00 UTC, which is 19:00 at -03:00.
    private let now = Date(timeIntervalSince1970: 1_796_853_600)
    private let buenosAires = TimeZone(secondsFromGMT: -3 * 3600)!

    @Test func deleteMovesTheNoteToTheTrashWithBothFields() async throws {
        try await Sandbox.run { sandbox in
            let original = note(id: "old-idea", extra: "updated: \"2026-11-20T16:30:00-03:00\"\n")
            try sandbox.write("projects/site/old-idea.md", original)

            let trashed = try sandbox.folder.trash("projects/site/old-idea.md", now: now, timeZone: buenosAires)

            #expect(trashed == ".trash/old-idea.md")
            #expect(try sandbox.files() == [".trash/old-idea.md"])
            let before = rawLines(original)
            let after = rawLines(try sandbox.text(".trash/old-idea.md"))
            #expect(
                Array(after[5...6]) == [
                    "trashed_from: projects/site/old-idea.md\n", "trashed_at: \"2026-12-09T19:00:00-03:00\"\n",
                ])
            #expect(splice(after, replacing: 5..<7) == before)

            let index = try sandbox.folder.scan()
            #expect(index.list().isEmpty)
            let summary = try index.note(id: "old-idea")
            #expect(summary.path == ".trash/old-idea.md")
            #expect(summary.isTrashed)
            #expect(summary.updated == "2026-11-20T16:30:00-03:00")
        }
    }

    @Test func restorePutsTheNoteBackAndRemovesBothFields() async throws {
        try await Sandbox.run { sandbox in
            let original = note(id: "old-idea")
            try sandbox.write("projects/site/old-idea.md", original)
            let trashed = try sandbox.folder.trash("projects/site/old-idea.md")
            try FileManager.default.removeItem(at: sandbox.url("projects"))

            let restored = try sandbox.folder.restore(trashed)

            #expect(restored == "projects/site/old-idea.md")
            #expect(try sandbox.files() == ["projects/site/old-idea.md"])
            #expect(try sandbox.text("projects/site/old-idea.md") == original)
        }
    }

    @Test(arguments: Fixture.names)
    func trashThenRestoreGivesBackTheSameBytes(fixture: String) async throws {
        try await Sandbox.run { sandbox in
            let original = try Fixture.data(fixture)
            try sandbox.write("sub/\(fixture)", original)

            let trashed = try sandbox.folder.trash("sub/\(fixture)", now: now, timeZone: buenosAires)

            let inTrash = try NoteDocument(contentsOf: sandbox.url(trashed))
            #expect(inTrash.frontMatter.trashedFrom == "sub/\(fixture)")
            #expect(inTrash.frontMatter.trashedAt == "2026-12-09T19:00:00-03:00")
            #expect(inTrash.body == NoteDocument(contents: String(decoding: original, as: UTF8.self)).body)
            if try Fixture.document(fixture).hasFrontMatter {
                // Only the two new lines differ: taking them out gives the original bytes.
                let lines = rawLines(try sandbox.text(trashed))
                let kept = lines.filter { !$0.hasPrefix("trashed_from:") && !$0.hasPrefix("trashed_at:") }
                #expect(lines.count == kept.count + 2)
                #expect(Data(kept.joined().utf8) == original)
            }

            let restored = try sandbox.folder.restore(trashed)

            #expect(restored == "sub/\(fixture)")
            #expect(try sandbox.data(restored) == original)
            #expect(try sandbox.files() == ["sub/\(fixture)"])
        }
    }

    /// Spec section 6, the exception: restore cannot tell an empty front matter from the one trash created.
    @Test func anEmptyFrontMatterIsDroppedByTrashThenRestore() async throws {
        try await Sandbox.run { sandbox in
            let original = try SpecFixture.data("valid/empty-front-matter.md")
            #expect(original == Data("---\n---\nbody\n".utf8))
            try sandbox.write("empty-front-matter.md", original)

            let trashed = try sandbox.folder.trash("empty-front-matter.md", now: now, timeZone: buenosAires)

            #expect(
                try sandbox.text(trashed)
                    == "---\ntrashed_from: empty-front-matter.md\ntrashed_at: \"2026-12-09T19:00:00-03:00\"\n---\nbody\n"
            )

            let restored = try sandbox.folder.restore(trashed)

            #expect(restored == "empty-front-matter.md")
            #expect(try sandbox.text(restored) == "body\n")
            #expect(try sandbox.files() == ["empty-front-matter.md"])
        }
    }

    @Test func aPlainNoteWithNoFrontMatterComesBackByteForByte() async throws {
        try await Sandbox.run { sandbox in
            let original = try SpecFixture.data("valid/no-front-matter.md")
            #expect(!NoteDocument(contents: String(decoding: original, as: UTF8.self)).hasFrontMatter)
            try sandbox.write("no-front-matter.md", original)

            let trashed = try sandbox.folder.trash("no-front-matter.md", now: now, timeZone: buenosAires)

            #expect(try sandbox.data(trashed) != original)
            #expect(try sandbox.folder.read(trashed).document.frontMatter.trashedFrom == "no-front-matter.md")

            let restored = try sandbox.folder.restore(trashed)

            #expect(restored == "no-front-matter.md")
            #expect(try sandbox.data(restored) == original)
        }
    }

    @Test func aTakenNameInTheTrashGetsASuffixAndNothingIsOverwritten() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("a/idea.md", note(id: "first"))
            try sandbox.write("b/idea.md", note(id: "second"))
            try sandbox.write("c/idea.md", note(id: "third"))

            #expect(try sandbox.folder.trash("a/idea.md") == ".trash/idea.md")
            #expect(try sandbox.folder.trash("b/idea.md") == ".trash/idea-2.md")
            #expect(try sandbox.folder.trash("c/idea.md") == ".trash/idea-3.md")

            let trashed = try sandbox.folder.list(trashed: true)
            #expect(trashed.map(\.id) == ["second", "third", "first"])
            #expect(trashed.map(\.path) == [".trash/idea-2.md", ".trash/idea-3.md", ".trash/idea.md"])
            #expect(try sandbox.folder.read(".trash/idea-2.md").document.frontMatter.trashedFrom == "b/idea.md")
        }
    }

    @Test func restoreToATakenPathGetsANewName() async throws {
        try await Sandbox.run { sandbox in
            let original = note(id: "first")
            try sandbox.write("idea.md", original)
            let trashed = try sandbox.folder.trash("idea.md")
            let replacement = note(id: "second")
            try sandbox.write("idea.md", replacement)

            let restored = try sandbox.folder.restore(trashed)

            #expect(restored == "idea-2.md")
            #expect(try sandbox.text("idea.md") == replacement)
            #expect(try sandbox.text("idea-2.md") == original)
            #expect(try sandbox.files() == ["idea-2.md", "idea.md"])
        }
    }

    @Test func restoreUsesTheOriginalNameEvenWhenTheTrashNameHasASuffix() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("a/idea.md", note(id: "first"))
            try sandbox.write("b/idea.md", note(id: "second"))
            _ = try sandbox.folder.trash("a/idea.md")
            let second = try sandbox.folder.trash("b/idea.md")

            #expect(try sandbox.folder.restore(second) == "b/idea.md")
            #expect(try sandbox.text("b/idea.md") == note(id: "second"))
        }
    }

    @Test(arguments: [
        "../../outside.md", "/tmp/outside.md", ".trash/still-trashed.md", ".git/hidden.md", "sub/.cache/hidden.md",
        "notes.txt", "x.conflict-20261209T212000Z.md", ".trash", "",
    ])
    func anUnsafeTrashedFromRestoresToTheRoot(trashedFrom: String) async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write(".trash/idea.md", note(id: "idea", extra: "trashed_from: \"\(trashedFrom)\"\n"))

            let restored = try sandbox.folder.restore(".trash/idea.md")

            #expect(restored == "idea.md")
            #expect(try sandbox.files() == ["idea.md"])
            #expect(try sandbox.text("idea.md") == note(id: "idea"))
            #expect(try sandbox.folder.list().map(\.id) == ["idea"])
        }
    }

    @Test func aTrashedFileWithoutTheFieldsRestoresToTheRootUnchanged() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write(".trash/dropped-here.md", "---\n---\nbody\n")

            #expect(try sandbox.folder.restore(".trash/dropped-here.md") == "dropped-here.md")
            #expect(try sandbox.text("dropped-here.md") == "---\n---\nbody\n")
        }
    }

    @Test func trashAndRestoreRefuseTheWrongSide() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("live.md", note(id: "live"))
            try sandbox.write(".trash/gone.md", note(id: "gone"))

            #expect {
                try sandbox.folder.trash(".trash/gone.md")
            } throws: { error in
                if case NotesFolderError.alreadyTrashed(let path) = error { return path == ".trash/gone.md" }
                return false
            }
            #expect {
                try sandbox.folder.restore("live.md")
            } throws: { error in
                if case NotesFolderError.notTrashed(let path) = error { return path == "live.md" }
                return false
            }
            #expect(throws: NoteFileError.self) { try sandbox.folder.trash("missing.md") }
            #expect(throws: NoteFileError.self) { try sandbox.folder.restore(".trash/missing.md") }
            #expect(try sandbox.files() == [".trash/gone.md", "live.md"])
            #expect(try sandbox.text("live.md") == note(id: "live"))
        }
    }

    @Test func aFileThatIsNotUTF8StaysWhereItIs() async throws {
        try await Sandbox.run { sandbox in
            let bytes = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])
            try sandbox.write("latin1.md", bytes)

            #expect(throws: NoteFileError.self) { try sandbox.folder.trash("latin1.md") }
            #expect(try sandbox.files() == ["latin1.md"])
            #expect(try sandbox.data("latin1.md") == bytes)
        }
    }

    @Test func trashedAtInUTCEndsInZ() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let trashed = try sandbox.folder.trash("note.md", now: now, timeZone: TimeZone(identifier: "UTC")!)
            #expect(try sandbox.folder.read(trashed).document.frontMatter.trashedAt == "2026-12-09T22:00:00Z")
        }
    }

    @Test func aCustomTrashPathIsUsed() async throws {
        try await Sandbox.run(trashPath: "Archive/Trash") { sandbox in
            try sandbox.write("note.md", note(id: "note"))

            let trashed = try sandbox.folder.trash("note.md")

            #expect(trashed == "Archive/Trash/note.md")
            #expect(try sandbox.folder.list().isEmpty)
            #expect(try sandbox.folder.list(trashed: true).map(\.path) == ["Archive/Trash/note.md"])
            #expect(try sandbox.folder.restore(trashed) == "note.md")
            #expect(try sandbox.text("note.md") == note(id: "note"))
        }
    }
}
