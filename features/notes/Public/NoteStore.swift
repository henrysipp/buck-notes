import Foundation
import Notes

public protocol NoteStore: Sendable {
    /// Newest first.
    func all() -> [Note]
    func save(_ note: Note)
    func delete(_ id: UUID)
}
