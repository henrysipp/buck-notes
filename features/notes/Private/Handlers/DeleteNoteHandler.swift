import Foundation
import Intents
import NoteStore
import NotesIntents
import Notes

public struct DeleteNoteHandler: IntentHandler {
    private let tools: Tools

    public init(tools: Tools) { self.tools = tools }

    public func handle(_ intent: DeleteNoteIntent) {
        guard let id = UUID(uuidString: intent.id) else { return }
        tools.noteStore.delete(id)
    }
}
