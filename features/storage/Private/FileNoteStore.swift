import Foundation
import NoteStoreSocket
import Notes

/// Keeps every note in one JSON file under Application Support.
public final class FileNoteStore: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private var notes: [UUID: Note]

    public init() {
        let folder = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "notes")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appending(path: "notes.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Note].self, from: $0) }
        notes = Dictionary(uniqueKeysWithValues: (saved ?? []).map { ($0.id, $0) })
    }

    public func all() -> [Note] {
        lock.withLock { notes.values.sorted { $0.modified > $1.modified } }
    }

    public func save(_ note: Note) {
        lock.withLock {
            notes[note.id] = note
            write()
        }
    }

    public func delete(_ id: UUID) {
        lock.withLock {
            notes[id] = nil
            write()
        }
    }

    private func write() {
        try? JSONEncoder().encode(Array(notes.values)).write(to: file, options: .atomic)
    }
}
