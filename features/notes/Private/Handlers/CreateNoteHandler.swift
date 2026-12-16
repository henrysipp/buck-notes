import Intents
import NoteStore
import NotesIntents
import Notes
import os

public struct CreateNoteHandler: IntentHandler {
    private let tools: Tools

    public init(tools: Tools) { self.tools = tools }

    public func handle(_ intent: CreateNoteIntent) {
        tools.noteStore.save(Note(body: intent.body))
        tools.logger.debug("Created a note")
    }
}
