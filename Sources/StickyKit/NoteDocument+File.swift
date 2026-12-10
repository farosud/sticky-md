import Foundation

extension NoteDocument {
    /// Reads a note file. Throws `NoteFileError` when the file cannot be read or is not UTF-8.
    public init(contentsOf url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw NoteFileError.readFailed(url, underlying: error)
        }
        guard let contents = String(validating: data, as: UTF8.self) else { throw NoteFileError.notUTF8(url) }
        self.init(contents: contents)
    }

    /// Writes the note atomically: a temp file in the same folder, then a rename over the target.
    ///
    /// Readers see the old file or the new one, never a partial write. Throws `NoteFileError.writeFailed`.
    public func write(to url: URL) throws {
        let fileManager = FileManager.default
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try Data(serialized().utf8).write(to: temporary, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            if let permissions = try? fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] {
                try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: temporary.path)
            }
            guard rename(temporary.path, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw NoteFileError.writeFailed(url, underlying: error)
        }
    }
}
