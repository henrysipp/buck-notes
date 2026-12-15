import Foundation
import Intents
import NoteTools

public struct DeleteNoteHandler: DeleteNoteHandling {
    private let tools: NoteTools

    public init(tools: NoteTools) { self.tools = tools }

    public func handle(_ intent: DeleteNoteIntent) {
        guard let id = UUID(uuidString: intent.id) else { return }
        tools.noteStore.delete(id)
    }
}
