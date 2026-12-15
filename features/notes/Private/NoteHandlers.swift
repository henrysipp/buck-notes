import Foundation
import Intents
import NoteStoreSocket
import Notes

public enum CreateNoteHandler {
    public static func handle(_ intent: CreateNoteIntent, dispatcher: IntentDispatcher, noteStore: any NoteStore) {
        noteStore.save(Note(body: intent.body))
    }
}

public enum DeleteNoteHandler {
    public static func handle(_ intent: DeleteNoteIntent, dispatcher: IntentDispatcher, noteStore: any NoteStore) {
        guard let id = UUID(uuidString: intent.id) else { return }
        noteStore.delete(id)
    }
}
