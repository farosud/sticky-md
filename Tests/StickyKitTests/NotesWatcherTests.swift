import Foundation
import StickyKit
import Testing

/// Watcher tests run one at a time so the 1 s budget of the ticket is measured without the others competing.
@Suite(.serialized) struct NotesWatcherTests {
    /// The ticket's budget: a change is reported within one second.
    private let budget = Duration.seconds(1)

    /// Starts a watcher on `sandbox`, runs `action`, and returns the first `count` changes with the time the last
    /// one took to arrive. Gives up after 10 s (returning what it has), so a miss fails an expectation, not a hang.
    private func changes(
        _ count: Int = 1, in sandbox: Sandbox, after action: () throws -> Void
    ) async throws -> (changes: [NoteChange], elapsed: Duration) {
        let watcher = try NotesWatcher(folder: sandbox.folder)
        defer { watcher.stop() }
        let giveUp = Task {
            try await Task.sleep(for: .seconds(10))
            watcher.stop()
        }
        defer { giveUp.cancel() }

        try action()
        let start = ContinuousClock.now
        var seen: [NoteChange] = []
        for await change in watcher.changes {
            seen.append(change)
            if seen.count == count { break }
        }
        return (seen, ContinuousClock.now - start)
    }

    @Test func reportsACreatedNote() async throws {
        try await Sandbox.run { sandbox in
            let result = try await changes(in: sandbox) {
                try sandbox.write("new.md", note(id: "new"))
            }
            #expect(result.changes == [.created(path: "new.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsANoteCreatedInANewSubfolder() async throws {
        try await Sandbox.run { sandbox in
            let result = try await changes(in: sandbox) {
                try sandbox.write("projects/site/launch.md", note(id: "launch"))
            }
            #expect(result.changes == [.created(path: "projects/site/launch.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsANoteModifiedInPlace() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("sub/note.md", note(id: "note"))
            let result = try await changes(in: sandbox) {
                try sandbox.write("sub/note.md", note(id: "note", title: "Edited outside"))
            }
            #expect(result.changes == [.modified(path: "sub/note.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsAnAtomicSaveAsOneModification() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            try sandbox.write("other.md", note(id: "other"))
            let result = try await changes(2, in: sandbox) {
                var file = try sandbox.folder.read("note.md")
                file.document.set("title", to: "Saved by StickyKit")
                _ = try sandbox.folder.save(file.document, to: "note.md", ifHash: file.hash)
                try FileManager.default.removeItem(at: sandbox.url("other.md"))
            }
            // Had the save been reported twice (temp file, rename), the second change would not be the deletion.
            #expect(Set(result.changes) == [.modified(path: "note.md"), .deleted(path: "other.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsADeletedNote() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let result = try await changes(in: sandbox) {
                try FileManager.default.removeItem(at: sandbox.url("note.md"))
            }
            #expect(result.changes == [.deleted(path: "note.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsARenamedNote() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("old-name.md", note(id: "note"))
            let result = try await changes(in: sandbox) {
                try FileManager.default.moveItem(at: sandbox.url("old-name.md"), to: sandbox.url("new-name.md"))
            }
            #expect(result.changes == [.renamed(from: "old-name.md", to: "new-name.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsAMoveToAnotherFolderAsARename() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            try FileManager.default.createDirectory(at: sandbox.url("archive"), withIntermediateDirectories: true)
            let result = try await changes(in: sandbox) {
                try FileManager.default.moveItem(at: sandbox.url("note.md"), to: sandbox.url("archive/note.md"))
            }
            #expect(result.changes == [.renamed(from: "note.md", to: "archive/note.md")])
            #expect(result.elapsed < budget)
        }
    }

    @Test func reportsTrashingAsLeavingTheFolderAndArrivingInTheTrash() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let result = try await changes(2, in: sandbox) {
                _ = try sandbox.folder.trash("note.md")
            }
            // One batch sees delete + create; if FSEvents splits the move from the patch it is a rename + modify.
            let asOneStep: Set<NoteChange> = [.deleted(path: "note.md"), .created(path: ".trash/note.md")]
            let asTwoSteps: Set<NoteChange> = [
                .renamed(from: "note.md", to: ".trash/note.md"), .modified(path: ".trash/note.md"),
            ]
            #expect(Set(result.changes) == asOneStep || Set(result.changes) == asTwoSteps)
            #expect(result.elapsed < budget)
        }
    }

    @Test func staysSilentAboutFilesThatAreNotNotesAndSavesThatChangeNothing() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            let result = try await changes(in: sandbox) {
                try sandbox.write("readme.txt", "not a note")
                try sandbox.write("note.conflict-20261209T212000Z.md", note(id: "note"))
                try sandbox.write(".git/config.md", "not scanned")
                try sandbox.write("note.md", note(id: "note"))
                try sandbox.write("marker.md", note(id: "marker"))
            }
            #expect(result.changes == [.created(path: "marker.md")])
        }
    }

    @Test func reportsChangesMadeOneAfterAnother() async throws {
        try await Sandbox.run { sandbox in
            let watcher = try NotesWatcher(folder: sandbox.folder)
            defer { watcher.stop() }
            let giveUp = Task {
                try await Task.sleep(for: .seconds(10))
                watcher.stop()
            }
            defer { giveUp.cancel() }
            var iterator = watcher.changes.makeAsyncIterator()

            try sandbox.write("note.md", note(id: "note"))
            #expect(await iterator.next() == .created(path: "note.md"))
            try sandbox.write("note.md", note(id: "note", title: "Second version"))
            #expect(await iterator.next() == .modified(path: "note.md"))
            try FileManager.default.moveItem(at: sandbox.url("note.md"), to: sandbox.url("renamed.md"))
            #expect(await iterator.next() == .renamed(from: "note.md", to: "renamed.md"))
            try FileManager.default.removeItem(at: sandbox.url("renamed.md"))
            #expect(await iterator.next() == .deleted(path: "renamed.md"))
        }
    }

    @Test func stopEndsTheStream() async throws {
        try await Sandbox.run { sandbox in
            let watcher = try NotesWatcher(folder: sandbox.folder)
            watcher.stop()
            watcher.stop()
            try sandbox.write("late.md", note(id: "late"))
            var seen: [NoteChange] = []
            for await change in watcher.changes { seen.append(change) }
            #expect(seen.isEmpty)
        }
    }

    @Test func aMissingFolderCannotBeWatched() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("stickykit-\(UUID().uuidString)")
        #expect {
            _ = try NotesWatcher(folder: NotesFolder(root: missing))
        } throws: { error in
            if case NotesFolderError.watchFailed = error { return true }
            return false
        }
    }
}
