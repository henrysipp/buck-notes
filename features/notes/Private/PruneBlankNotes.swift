import NoteStore
import Notes
import StartupJob

public struct PruneBlankNotes: StartupJob {
    private let tools: Tools

    public init(tools: Tools) { self.tools = tools }

    public func run() async {
        for note in tools.noteStore.all() where note.isBlank {
            tools.noteStore.delete(note.id)
        }
    }
}
