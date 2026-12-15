import NoteStoreSocket
import Notes
import StartupJobSocket

public struct PruneBlankNotes: StartupJob {
    private let store: any NoteStore

    public init(noteStore: any NoteStore) { store = noteStore }

    public func run() async {
        for note in store.all() where note.isBlank {
            store.delete(note.id)
        }
    }
}
