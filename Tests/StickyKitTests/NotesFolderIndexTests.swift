import Foundation
import StickyKit
import Testing

@Suite struct NotesFolderIndexTests {
    @Test func listsTheFieldsOfEachNote() async throws {
        try await Sandbox.run { sandbox in
            let full = """
                ---
                id: "full"
                title: "Launch"
                color: "#FFEB3B"
                pinned: true
                status: "done"
                tags: ["work", "2026"]
                updated: "2026-12-09T19:00:00-03:00"
                ---
                Body.

                """
            try sandbox.write("projects/site/launch.md", full)
            try sandbox.write("bare.md", "Just text, no front matter.\n")

            let notes = try sandbox.folder.list()

            #expect(notes.map(\.path) == ["bare.md", "projects/site/launch.md"])
            let launch = notes[1]
            #expect(launch.id == "full")
            #expect(launch.title == "Launch")
            #expect(launch.color == NoteColor(text: "#FFEB3B"))
            #expect(launch.pinned)
            #expect(launch.status == .done)
            #expect(launch.tags == ["work", "2026"])
            #expect(launch.updated == "2026-12-09T19:00:00-03:00")
            #expect(!launch.isTrashed)
            #expect(launch.hash == ContentHash(data: Data(full.utf8)))

            let bare = notes[0]
            #expect(bare.id == nil)
            #expect(bare.title == nil)
            #expect(bare.color == nil)
            #expect(!bare.pinned)
            #expect(bare.status == nil)
            #expect(bare.tags.isEmpty)
            #expect(bare.updated == nil)
        }
    }

    @Test func skipsTheTrashUnlessAsked() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("live.md", note(id: "live"))
            try sandbox.write("sub/deeper/also-live.md", note(id: "also-live"))
            try sandbox.write(".trash/gone.md", note(id: "gone"))

            #expect(try sandbox.folder.list().map(\.path) == ["live.md", "sub/deeper/also-live.md"])
            let trashed = try sandbox.folder.list(trashed: true)
            #expect(trashed.map(\.path) == [".trash/gone.md"])
            #expect(trashed.allSatisfy { $0.isTrashed })
            #expect(try sandbox.folder.scan().notes.map(\.id) == ["gone", "live", "also-live"])
        }
    }

    @Test func skipsWhatIsNotANote() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("note.md", note(id: "note"))
            try sandbox.write("note.conflict-20261209T212000Z.md", note(id: "note"))
            try sandbox.write("note.conflict-20261209T212000Z-2.md", note(id: "note"))
            try sandbox.write(".trash/old.conflict-20261209T212000Z.md", note(id: "note"))
            try sandbox.write(".git/readme.md", note(id: "in-dot-folder"))
            try sandbox.write("sub/.obsidian/x.md", note(id: "in-nested-dot-folder"))
            try sandbox.write(".hidden.md", note(id: "dot-file"))
            try sandbox.write("sticky.config.yml", "spec_version: \"0.2\"\n")
            try sandbox.write("readme.txt", "not markdown")
            try sandbox.write(".note.md.1234.tmp", "half written")
            try FileManager.default.createDirectory(at: sandbox.url("folder.md"), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: sandbox.url("link.md"), withDestinationURL: sandbox.url("note.md"))
            try FileManager.default.createSymbolicLink(at: sandbox.url("loop"), withDestinationURL: sandbox.root)

            let index = try sandbox.folder.scan()

            #expect(index.notes.map(\.path) == ["note.md"])
            #expect(index.duplicates.isEmpty)
            #expect(index.unreadable.isEmpty)
        }
    }

    @Test func reportsDuplicateIDsAndListsEveryFile() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("a.md", note(id: "same"))
            try sandbox.write("sub/b.md", note(id: "same", title: "Another"))
            try sandbox.write(".trash/c.md", note(id: "same"))
            try sandbox.write("d.md", note(id: "twice"))
            try sandbox.write(".trash/d.md", note(id: "twice"))
            try sandbox.write("unique.md", note(id: "unique"))
            try sandbox.write("no-id-1.md", "one\n")
            try sandbox.write("no-id-2.md", "two\n")

            let index = try sandbox.folder.scan()

            #expect(index.duplicates.map(\.id) == ["same", "twice"])
            #expect(index.duplicates.map(\.paths) == [[".trash/c.md", "a.md", "sub/b.md"], [".trash/d.md", "d.md"]])
            #expect(index.notes.count == 8)
            #expect(index.list().filter { $0.id == "same" }.map(\.title) == ["A note", "Another"])
            #expect(try index.note(id: "unique").path == "unique.md")
            #expect {
                try index.note(id: "same")
            } throws: { error in
                guard case NotesFolderError.duplicateID(let id, let paths) = error else { return false }
                return id == "same" && paths == [".trash/c.md", "a.md", "sub/b.md"]
            }
            #expect {
                try index.note(id: "missing")
            } throws: { error in
                if case NotesFolderError.noteNotFound(let id) = error { return id == "missing" }
                return false
            }
        }
    }

    @Test func findsATrashedNoteByID() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write(".trash/gone.md", note(id: "gone"))
            let found = try sandbox.folder.scan().note(id: "gone")
            #expect(found.path == ".trash/gone.md")
            #expect(found.isTrashed)
        }
    }

    @Test func reportsFilesItCannotReadAndKeepsGoing() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("good.md", note(id: "good"))
            try sandbox.write("latin1.md", Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))

            let index = try sandbox.folder.scan()

            #expect(index.notes.map(\.path) == ["good.md"])
            #expect(index.unreadable.map(\.path) == ["latin1.md"])
            guard case .notUTF8? = index.unreadable.first?.error else {
                Issue.record("expected notUTF8, got \(String(describing: index.unreadable.first?.error))")
                return
            }
        }
    }

    @Test func aCustomTrashPathIsTheOnlyDotFolderScanned() async throws {
        try await Sandbox.run(trashPath: ".app/trash") { sandbox in
            try sandbox.write("live.md", note(id: "live"))
            try sandbox.write(".app/trash/gone.md", note(id: "gone"))
            try sandbox.write(".app/cache.md", note(id: "not-a-note"))
            try sandbox.write(".app/other/x.md", note(id: "not-a-note-either"))
            try sandbox.write(".trash/plain-dot-folder.md", note(id: "ignored"))

            #expect(try sandbox.folder.list().map(\.path) == ["live.md"])
            #expect(try sandbox.folder.list(trashed: true).map(\.path) == [".app/trash/gone.md"])
        }
    }

    @Test func aMissingFolderThrowsScanFailed() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("stickykit-\(UUID().uuidString)")
        #expect {
            try NotesFolder(root: missing).scan()
        } throws: { error in
            if case NotesFolderError.scanFailed = error { return true }
            return false
        }
    }

    @Test(arguments: ["", "/etc/passwd", "../outside.md", "a/../../b.md", "a//b.md", "./a.md", "a/"])
    func refusesPathsThatCouldLeaveTheFolder(path: String) async throws {
        try await Sandbox.run { sandbox in
            #expect {
                try sandbox.folder.read(path)
            } throws: { error in
                if case NotesFolderError.invalidPath(let rejected) = error { return rejected == path }
                return false
            }
            #expect(throws: NotesFolderError.self) { try NotesFolder(root: sandbox.root, trashPath: path) }
        }
    }

    @Test func readGivesTheDocumentAndTheHashOfItsBytes() async throws {
        try await Sandbox.run { sandbox in
            let data = try Fixture.data("crlf.md")
            try sandbox.write("sub/crlf.md", data)

            let file = try sandbox.folder.read("sub/crlf.md")

            #expect(file.path == "sub/crlf.md")
            #expect(Data(file.document.serialized().utf8) == data)
            #expect(file.hash == ContentHash(data: data))
            #expect(try sandbox.folder.hash(of: "sub/crlf.md") == file.hash)
            #expect(try sandbox.folder.hash(of: "sub/missing.md") == nil)
        }
    }

    @Test func aContentHashIsSHA256InTheSpecForm() {
        let empty = ContentHash(data: Data())
        #expect(empty.text == "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(ContentHash(text: empty.text) == empty)
        #expect(ContentHash(text: empty.text.uppercased()) == nil)
        #expect(ContentHash(text: "sha256:" + String(repeating: "A", count: 64))?.text.hasSuffix("aaaa") == true)
        #expect(ContentHash(text: "sha256:abc") == nil)
        #expect(ContentHash(text: "md5:" + String(repeating: "a", count: 64)) == nil)
        #expect(ContentHash(text: "sha256:" + String(repeating: "g", count: 64)) == nil)
    }
}
