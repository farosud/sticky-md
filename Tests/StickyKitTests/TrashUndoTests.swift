import Foundation
import Testing

@testable import StickyKit

/// What `trash` does when patching the moved file fails (forced with the `afterMove` seam).
@Suite struct TrashUndoTests {
    private let now = Date(timeIntervalSince1970: 1_796_853_600)
    private struct PatchFailed: Error {}

    @Test func aFailedPatchPutsTheNoteBackWhereItWas() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("sub/note.md", note(id: "note"))

            #expect(throws: PatchFailed.self) {
                try sandbox.folder.trash("sub/note.md", now: now, timeZone: .gmt) { _ in throw PatchFailed() }
            }

            #expect(try sandbox.text("sub/note.md") == note(id: "note"))
            #expect(try sandbox.files() == ["sub/note.md"])
        }
    }

    @Test func whenTheUndoFailsTheErrorSaysWhereTheNoteIs() async throws {
        try await Sandbox.run { sandbox in
            try sandbox.write("sub/note.md", note(id: "note"))
            let newcomer = note(id: "newcomer")

            // Another app reuses the old path right after the move, so the note cannot go back there.
            let error = #expect(throws: NotesFolderError.self) {
                try sandbox.folder.trash("sub/note.md", now: now, timeZone: .gmt) { _ in
                    try sandbox.write("sub/note.md", newcomer)
                    throw PatchFailed()
                }
            }

            guard case .undoFailed(let strandedAt, let origin, let cause, let underlying)? = error else {
                Issue.record("expected undoFailed, got \(String(describing: error))")
                return
            }
            #expect(strandedAt == sandbox.url(".trash/note.md"))
            #expect(origin == sandbox.url("sub/note.md"))
            #expect(cause is PatchFailed)
            #expect((underlying as? POSIXError)?.code == .EEXIST)
            #expect(try sandbox.text(".trash/note.md") == note(id: "note"))
            #expect(try sandbox.text("sub/note.md") == newcomer)
            #expect(try sandbox.files() == [".trash/note.md", "sub/note.md"])
        }
    }
}
