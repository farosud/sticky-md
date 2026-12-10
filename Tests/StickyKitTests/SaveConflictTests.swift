import Foundation
import StickyKit
import Testing

@Suite struct SaveConflictTests {
    /// 2026-12-09 21:20:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_851_200)

    @Test func aFreshHashWritesOnlyTheChangedLine() async throws {
        try await Sandbox.run { sandbox in
            let original = try Fixture.data("unknown-fields-comments.md")
            try sandbox.write("note.md", original)

            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "Renamed")
            let outcome = try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash)

            let written = try sandbox.data("note.md")
            #expect(outcome == .saved(ContentHash(data: written)))
            #expect(written == Data(file.document.serialized().utf8))
            let before = rawLines(String(decoding: original, as: UTF8.self))
            let after = rawLines(String(decoding: written, as: UTF8.self))
            #expect(changedLines(before, after).count == 1)
            #expect(try sandbox.files() == ["note.md"])
        }
    }

    @Test func aStaleHashWritesAConflictCopyAndLeavesTheOriginalAlone() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("projects/launch.md", note(id: "launch"))
            var file = try sandbox.folder.read("projects/launch.md")

            let outsideEdit = Data(note(id: "launch", title: "Edited in another app").utf8)
            try sandbox.write("projects/launch.md", outsideEdit)

            file.document.set("title", to: "Edited here")
            let outcome = try sandbox.folder.save(file.document, to: "projects/launch.md", ifHash: file.hash, now: now)

            #expect(outcome == .conflict(path: "projects/launch.conflict-20261209T212000Z.md"))
            #expect(try sandbox.data("projects/launch.md") == outsideEdit)
            #expect(
                try sandbox.data("projects/launch.conflict-20261209T212000Z.md")
                    == Data(file.document.serialized().utf8))
            #expect(
                try sandbox.files() == ["projects/launch.conflict-20261209T212000Z.md", "projects/launch.md"])

            let index = try sandbox.folder.scan()
            #expect(index.notes.map(\.path) == ["projects/launch.md"])
            #expect(index.duplicates.isEmpty)
        }
    }

    @Test func twoConflictsInTheSameSecondGetDifferentNames() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let stale = ContentHash(data: Data("something else".utf8))
            let mine = NoteDocument(contents: note(id: "note", title: "Mine"))
            let alsoMine = NoteDocument(contents: note(id: "note", title: "Also mine"))

            let first = try sandbox.folder.save(mine, to: "note.md", ifHash: stale, now: now)
            let second = try sandbox.folder.save(alsoMine, to: "note.md", ifHash: stale, now: now)

            #expect(first == .conflict(path: "note.conflict-20261209T212000Z.md"))
            #expect(second == .conflict(path: "note.conflict-20261209T212000Z-2.md"))
            #expect(try sandbox.text("note.conflict-20261209T212000Z.md") == mine.serialized())
            #expect(try sandbox.text("note.conflict-20261209T212000Z-2.md") == alsoMine.serialized())
            #expect(try sandbox.text("note.md") == note(id: "note"))
            #expect(try sandbox.folder.scan().notes.map(\.path) == ["note.md"])
        }
    }

    @Test func savingWithoutChangesDoesNotRewriteTheFile() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", try Fixture.data("crlf.md"))
            let attributesBefore = try FileManager.default.attributesOfItem(atPath: sandbox.url("note.md").path)

            let file = try sandbox.folder.read("note.md")
            let outcome = try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash)

            #expect(outcome == .saved(file.hash))
            let attributesAfter = try FileManager.default.attributesOfItem(atPath: sandbox.url("note.md").path)
            #expect(attributesAfter[.systemFileNumber] as? Int == attributesBefore[.systemFileNumber] as? Int)
            #expect(attributesAfter[.modificationDate] as? Date == attributesBefore[.modificationDate] as? Date)
            #expect(try sandbox.data("note.md") == Fixture.data("crlf.md"))
        }
    }

    @Test func aNilHashCreatesTheNoteAndItsFolders() async throws {
        try await Sandbox.run { sandbox in
            let document = NoteDocument(contents: note(id: "new"))

            let outcome = try sandbox.folder.save(document, to: "inbox/2026/new.md", ifHash: nil)

            #expect(outcome == .saved(ContentHash(data: Data(document.serialized().utf8))))
            #expect(try sandbox.text("inbox/2026/new.md") == document.serialized())
            #expect(try sandbox.files() == ["inbox/2026/new.md"])
        }
    }

    @Test func creatingOverAFileSomeoneElseMadeIsAConflict() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("new.md", note(id: "theirs"))

            let outcome = try sandbox.folder.save(
                NoteDocument(contents: note(id: "mine")), to: "new.md", ifHash: nil, now: now)

            #expect(outcome == .conflict(path: "new.conflict-20261209T212000Z.md"))
            #expect(try sandbox.text("new.md") == note(id: "theirs"))
            #expect(try sandbox.text("new.conflict-20261209T212000Z.md") == note(id: "mine"))
        }
    }

    @Test func savingANoteThatWasDeletedOutsideIsAConflict() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("sub/note.md", note(id: "note"))
            var file = try sandbox.folder.read("sub/note.md")
            try FileManager.default.removeItem(at: sandbox.url("sub"))

            file.document.setBody("Still mine.\n")
            let outcome = try sandbox.folder.save(file.document, to: "sub/note.md", ifHash: file.hash, now: now)

            #expect(outcome == .conflict(path: "sub/note.conflict-20261209T212000Z.md"))
            #expect(try sandbox.files() == ["sub/note.conflict-20261209T212000Z.md"])
            #expect(try sandbox.text("sub/note.conflict-20261209T212000Z.md") == file.document.serialized())
        }
    }

    @Test func theSecondOfTwoWritersGetsTheConflict() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            var first = try sandbox.folder.read("note.md")
            var second = try sandbox.folder.read("note.md")

            first.document.set("title", to: "First")
            second.document.set("title", to: "Second")
            let firstOutcome = try sandbox.folder.save(first.document, to: "note.md", ifHash: first.hash, now: now)
            let secondOutcome = try sandbox.folder.save(second.document, to: "note.md", ifHash: second.hash, now: now)

            guard case .saved(let newHash) = firstOutcome else {
                Issue.record("first writer should save, got \(firstOutcome)")
                return
            }
            #expect(secondOutcome == .conflict(path: "note.conflict-20261209T212000Z.md"))
            #expect(try sandbox.text("note.md") == first.document.serialized())

            // With the hash it was handed back, the first writer can keep saving.
            first.document.set("title", to: "First again")
            #expect(try sandbox.folder.save(first.document, to: "note.md", ifHash: newHash, now: now) != secondOutcome)
            #expect(try sandbox.folder.read("note.md").document.frontMatter.title == "First again")
        }
    }
}
