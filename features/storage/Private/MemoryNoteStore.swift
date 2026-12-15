import Foundation
import NoteStoreSocket
import Notes

public final class MemoryNoteStore: NoteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var notes: [UUID: Note] = [:]

    public init() {}

    public func all() -> [Note] {
        lock.withLock { notes.values.sorted { $0.modified > $1.modified } }
    }

    public func save(_ note: Note) {
        lock.withLock { notes[note.id] = note }
    }

    public func delete(_ id: UUID) {
        lock.withLock { notes[id] = nil }
    }
}
