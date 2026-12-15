import Intents
import NoteTools
import Notes

public struct CreateNoteHandler: CreateNoteHandling {
    private let tools: NoteTools

    public init(tools: NoteTools) { self.tools = tools }

    public func handle(_ intent: CreateNoteIntent) {
        tools.noteStore.save(Note(body: intent.body))
    }
}
