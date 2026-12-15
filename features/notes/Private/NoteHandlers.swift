import Foundation
import Intents
import NoteTools
import Notes

public enum CreateNoteHandler {
    public static func handle(_ intent: CreateNoteIntent, dispatcher: IntentDispatcher, tools: NoteTools) {
        tools.noteStore.save(Note(body: intent.body))
    }
}

public enum DeleteNoteHandler {
    public static func handle(_ intent: DeleteNoteIntent, dispatcher: IntentDispatcher, tools: NoteTools) {
        guard let id = UUID(uuidString: intent.id) else { return }
        tools.noteStore.delete(id)
    }
}
