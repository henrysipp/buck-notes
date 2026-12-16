import Composition
import Intents
import NoteStore
import Notes
import NotesIntents
import StartupJob
import SwiftUI

@main
struct NotesApp: App {
    private let graph: Assembly
    @State private var model: NotesModel

    init() {
        let graph = Assembly()
        self.graph = graph
        _model = State(initialValue: NotesModel(dispatcher: graph.dispatcher, store: graph.noteStore))
    }

    var body: some Scene {
        WindowGroup {
            NotesView(model: model)
                .task {
                    await runStartupJobs(graph.startupJobs)
                    model.reload()
                }
        }
    }
}

@MainActor @Observable
final class NotesModel {
    private(set) var notes: [Note] = []
    var draft = ""
    private let dispatcher: any IntentDispatcher
    private let store: any NoteStore

    init(dispatcher: any IntentDispatcher, store: any NoteStore) {
        self.dispatcher = dispatcher
        self.store = store
    }

    func reload() { notes = store.all() }

    func add() {
        dispatcher.send(CreateNoteIntent(body: draft))
        draft = ""
        reload()
    }

    func delete(at offsets: IndexSet) {
        for index in offsets {
            dispatcher.send(DeleteNoteIntent(id: notes[index].id.uuidString))
        }
        reload()
    }
}

struct NotesView: View {
    @Bindable var model: NotesModel

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.notes) { note in
                    VStack(alignment: .leading) {
                        Text(note.title).font(.headline)
                        Text("^[\(note.wordCount) word](inflect: true)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onDelete(perform: model.delete)
            }
            .overlay {
                if model.notes.isEmpty {
                    ContentUnavailableView("No Notes", systemImage: "note.text")
                }
            }
            .navigationTitle("Notes")
            .safeAreaInset(edge: .bottom) {
                HStack {
                    TextField("New note", text: $model.draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button("Add", action: model.add)
                        .disabled(model.draft.allSatisfy(\.isWhitespace))
                }
                .padding()
                .background(.bar)
            }
        }
    }
}
