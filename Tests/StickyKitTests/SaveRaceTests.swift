import Foundation
import Synchronization
import Testing

@testable import StickyKit

/// Saves where something else touches the folder at an exact point of the save (via `SaveHooks`, never timing).
@Suite struct SaveRaceTests {
    /// 2026-12-09 21:20:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_851_200)
    private let conflictName = "note.conflict-20261209T212000Z.md"

    private struct Interrupted: Error {}

    /// The ways an outside app can change the file between the hash check and the swap.
    enum OutsideEdit: String, CaseIterable, Sendable {
        /// Rewrites the same file (same inode).
        case inPlace
        /// Writes a temp file and renames it over the note, as most editors do.
        case atomicReplace
    }

    @Test(arguments: OutsideEdit.allCases)
    func anEditBetweenTheCheckAndTheSwapIsKeptAndTheSaveIsAConflict(edit: OutsideEdit) async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "Edited here")
            let outside = Data(note(id: "note", title: "Edited in another app").utf8)

            var hooks = SaveHooks()
            hooks.beforeSwap = {
                switch edit {
                case .inPlace: try outside.write(to: sandbox.url("note.md"))
                case .atomicReplace: try outside.write(to: sandbox.url("note.md"), options: .atomic)
                }
            }
            let outcome = try sandbox.folder.save(
                file.document, to: "note.md", ifHash: file.hash, now: now, hooks: hooks)

            #expect(outcome == .conflict(path: conflictName))
            #expect(try sandbox.data("note.md") == outside)
            #expect(try sandbox.text(conflictName) == file.document.serialized())
            #expect(try sandbox.files() == [conflictName, "note.md"])
        }
    }

    @Test func anEditBeforeTheSecondCheckIsAConflict() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "Edited here")
            let outside = note(id: "note", title: "Edited in another app")

            var hooks = SaveHooks()
            hooks.beforeRecheck = { try sandbox.write("note.md", outside) }
            let outcome = try sandbox.folder.save(
                file.document, to: "note.md", ifHash: file.hash, now: now, hooks: hooks)

            #expect(outcome == .conflict(path: conflictName))
            #expect(try sandbox.text("note.md") == outside)
            #expect(try sandbox.text(conflictName) == file.document.serialized())
            #expect(try sandbox.files() == [conflictName, "note.md"])
        }
    }

    @Test func aNoteDeletedBetweenTheCheckAndTheSwapIsAConflict() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "Edited here")

            var hooks = SaveHooks()
            hooks.beforeSwap = { try FileManager.default.removeItem(at: sandbox.url("note.md")) }
            let outcome = try sandbox.folder.save(
                file.document, to: "note.md", ifHash: file.hash, now: now, hooks: hooks)

            #expect(outcome == .conflict(path: conflictName))
            #expect(try sandbox.text(conflictName) == file.document.serialized())
            #expect(try sandbox.files() == [conflictName])
        }
    }

    @Test func aFileThatAppearsWhileCreatingIsNotReplaced() async throws {
        try await Sandbox.run { sandbox in
            let mine = NoteDocument(contents: note(id: "mine"))

            var hooks = SaveHooks()
            hooks.beforeSwap = { try sandbox.write("note.md", note(id: "theirs")) }
            let outcome = try sandbox.folder.save(mine, to: "note.md", ifHash: nil, now: now, hooks: hooks)

            #expect(outcome == .conflict(path: conflictName))
            #expect(try sandbox.text("note.md") == note(id: "theirs"))
            #expect(try sandbox.text(conflictName) == mine.serialized())
            #expect(try sandbox.files() == [conflictName, "note.md"])
        }
    }

    @Test func aSaveLeavesNoTempFileAndKeepsThePermissions() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("sub/note.md", note(id: "note"))
            let path = sandbox.url("sub/note.md").path
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)

            var file = try sandbox.folder.read("sub/note.md")
            file.document.set("title", to: "Renamed")
            let outcome = try sandbox.folder.save(file.document, to: "sub/note.md", ifHash: file.hash)

            #expect(outcome == .saved(ContentHash(data: Data(file.document.serialized().utf8))))
            #expect(try sandbox.text("sub/note.md") == file.document.serialized())
            #expect(try sandbox.files() == ["sub/note.md"])
            let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
            #expect(permissions == 0o600)
        }
    }

    @Test func aSaveThatFailsHalfwayLeavesTheFolderAsItWas() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "Edited here")

            var hooks = SaveHooks()
            hooks.beforeSwap = { throw Interrupted() }
            #expect(throws: Interrupted.self) {
                try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash, now: now, hooks: hooks)
            }

            #expect(try sandbox.text("note.md") == note(id: "note"))
            #expect(try sandbox.files() == ["note.md"])
        }
    }

    @Test func withoutSwapSupportTheSaveStillWritesAndStillSeesAnEarlierEdit() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: sandbox.url("note.md").path)
            var file = try sandbox.folder.read("note.md")
            file.document.set("title", to: "First")

            var hooks = SaveHooks()
            hooks.swapUnsupported = true
            let saved = try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash, now: now, hooks: hooks)

            #expect(saved == .saved(ContentHash(data: Data(file.document.serialized().utf8))))
            #expect(try sandbox.text("note.md") == file.document.serialized())
            #expect(try sandbox.files() == ["note.md"])
            let attributes = try FileManager.default.attributesOfItem(atPath: sandbox.url("note.md").path)
            #expect(attributes[.posixPermissions] as? Int == 0o600)

            let outside = note(id: "note", title: "Edited in another app")
            hooks.beforeRecheck = { try sandbox.write("note.md", outside) }
            guard case .saved(let hash) = saved else { return }
            file.document.set("title", to: "Second")
            let outcome = try sandbox.folder.save(file.document, to: "note.md", ifHash: hash, now: now, hooks: hooks)

            #expect(outcome == .conflict(path: conflictName))
            #expect(try sandbox.text("note.md") == outside)
            #expect(try sandbox.files() == [conflictName, "note.md"])
        }
    }

    @Test func aConflictNameTakenAtTheLastMomentIsNotOverwritten() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let stale = ContentHash(data: Data("something else".utf8))
            let mine = NoteDocument(contents: note(id: "note", title: "Mine"))
            let theirs = note(id: "note", title: "Another writer's copy")

            // The other writer takes each name this save is about to use, twice in a row.
            let taken = Mutex<[String]>([])
            var hooks = SaveHooks()
            hooks.beforeConflictName = { candidate in
                let count = taken.withLock { $0.count }
                guard count < 2 else { return }
                try Data(theirs.utf8).write(to: candidate)
                taken.withLock { $0.append(candidate.lastPathComponent) }
            }
            let outcome = try sandbox.folder.save(mine, to: "note.md", ifHash: stale, now: now, hooks: hooks)

            let second = "note.conflict-20261209T212000Z-2.md"
            let third = "note.conflict-20261209T212000Z-3.md"
            #expect(taken.withLock { $0 } == [conflictName, second])
            #expect(outcome == .conflict(path: third))
            #expect(try sandbox.text(conflictName) == theirs)
            #expect(try sandbox.text(second) == theirs)
            #expect(try sandbox.text(third) == mine.serialized())
            #expect(try sandbox.files() == [second, third, conflictName, "note.md"].sorted())
        }
    }

    @Test func writersConflictingAtTheSameTimeEachGetTheirOwnCopy() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let stale = ContentHash(data: Data("something else".utf8))
            let writers = 24
            let folder = sandbox.folder
            let now = now

            let paths = Mutex<[Int: String]>([:])
            DispatchQueue.concurrentPerform(iterations: writers) { writer in
                let document = NoteDocument(contents: note(id: "note", title: "Writer \(writer)"))
                guard case .conflict(let path)? = try? folder.save(document, to: "note.md", ifHash: stale, now: now)
                else { return }
                paths.withLock { $0[writer] = path }
            }

            let byWriter = paths.withLock { $0 }
            #expect(byWriter.count == writers)
            #expect(Set(byWriter.values).count == writers)
            for (writer, path) in byWriter {
                #expect(try sandbox.text(path) == note(id: "note", title: "Writer \(writer)"))
            }
            #expect(try sandbox.text("note.md") == note(id: "note"))
            #expect(try sandbox.files() == (Array(byWriter.values) + ["note.md"]).sorted())
        }
    }

    @Test func ofManyWritersWithTheSameHashExactlyOneSavesAndTheRestKeepTheirCopies() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let hash = try sandbox.folder.read("note.md").hash
            let writers = 24
            let folder = sandbox.folder
            let now = now

            let outcomes = Mutex<[Int: SaveOutcome]>([:])
            DispatchQueue.concurrentPerform(iterations: writers) { writer in
                let document = NoteDocument(contents: note(id: "note", title: "Writer \(writer)"))
                guard let outcome = try? folder.save(document, to: "note.md", ifHash: hash, now: now) else { return }
                outcomes.withLock { $0[writer] = outcome }
            }

            let byWriter = outcomes.withLock { $0 }
            #expect(byWriter.count == writers)
            var winners: [Int] = []
            var copies: [String] = []
            for (writer, outcome) in byWriter {
                let text = note(id: "note", title: "Writer \(writer)")
                switch outcome {
                case .saved(let saved):
                    winners.append(writer)
                    #expect(saved == ContentHash(data: Data(text.utf8)))
                    #expect(try sandbox.text("note.md") == text)
                case .conflict(let path):
                    copies.append(path)
                    #expect(try sandbox.text(path) == text)
                }
            }
            #expect(winners.count == 1)
            #expect(Set(copies).count == writers - 1)
            #expect(try sandbox.files() == (copies + ["note.md"]).sorted())
        }
    }

    @Test(arguments: Fixture.names)
    func savingAFixtureUnchangedKeepsEveryByteAndTheSameFile(fixture: String) async throws {
        try await Sandbox.run { sandbox in
            let original = try Fixture.data(fixture)
            try sandbox.write("note.md", original)
            let inodeBefore =
                try FileManager.default.attributesOfItem(atPath: sandbox.url("note.md").path)[
                    .systemFileNumber] as? Int

            let file = try sandbox.folder.read("note.md")
            let outcome = try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash)

            #expect(outcome == .saved(ContentHash(data: original)))
            #expect(try sandbox.data("note.md") == original)
            let inodeAfter =
                try FileManager.default.attributesOfItem(atPath: sandbox.url("note.md").path)[
                    .systemFileNumber] as? Int
            #expect(inodeAfter == inodeBefore)
            #expect(try sandbox.files() == ["note.md"])
        }
    }

    @Test(arguments: Fixture.names)
    func savingAFixtureOverAnotherNoteWritesItsExactBytes(fixture: String) async throws {
        try await Sandbox.run { sandbox in
            let original = try Fixture.data(fixture)
            try sandbox.write("note.md", note(id: "placeholder"))
            let hash = try sandbox.folder.read("note.md").hash
            let document = NoteDocument(contents: String(decoding: original, as: UTF8.self))

            let outcome = try sandbox.folder.save(document, to: "note.md", ifHash: hash)

            #expect(outcome == .saved(ContentHash(data: original)))
            #expect(try sandbox.data("note.md") == original)
            #expect(try sandbox.files() == ["note.md"])
        }
    }
}
