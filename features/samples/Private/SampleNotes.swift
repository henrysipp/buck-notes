import Foundation
import NoteTools
import Notes
import StartupJob

public struct SampleNotes: StartupJob {
    private let tools: NoteTools

    public init(tools: NoteTools) { self.tools = tools }

    public func run() async {
        guard tools.noteStore.all().isEmpty else { return }
        let bodies = [
            "Groceries\noat milk, coffee, two lemons",
            "Trip ideas\n\nLisbon in April or the coast in June",
        ]
        for (offset, body) in bodies.enumerated() {
            tools.noteStore.save(Note(body: body, modified: Date(timeIntervalSinceNow: -60 * Double(offset))))
        }
    }
}
