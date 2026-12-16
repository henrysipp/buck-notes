import Composition
import Notes
import NotesIntents
import StartupJob

let graph = Assembly()
await runStartupJobs(graph.startupJobs)
graph.dispatcher.send(CreateNoteIntent(body: CommandLine.arguments.dropFirst().joined(separator: " ")))

for note in graph.noteStore.all() {
    print("\(note.title) (\(note.wordCount) words)")
}
