import Foundation
import NoteStoreSocket
import NoteTools
import Notes
import StartupJobSocket

public struct SampleNotes: StartupJob {
    private let store: any NoteStore

    public init(tools: NoteTools) { store = tools.noteStore }

    public func run() async {
        guard store.all().isEmpty else { return }
        let bodies = [
            "Groceries\noat milk, coffee, two lemons",
            "Trip ideas\n\nLisbon in April or the coast in June",
        ]
        for (offset, body) in bodies.enumerated() {
            store.save(Note(body: body, modified: Date(timeIntervalSinceNow: -60 * Double(offset))))
        }
    }
}
