import NoteStoreSocket
import NoteTools
import Notes
import StartupJobSocket

public struct PruneBlankNotes: StartupJob {
    private let store: any NoteStore

    public init(tools: NoteTools) { store = tools.noteStore }

    public func run() async {
        for note in store.all() where note.isBlank {
            store.delete(note.id)
        }
    }
}
