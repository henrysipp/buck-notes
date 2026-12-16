# Sockets, toolboxes and intent routing

Status: implemented, apart from the items marked as not built. `make test` covers it.

## Goal

Buck declares what each feature reads and offers, and Swift code creates the dependencies and passes them around.

- A wiring mistake fails the build.
- A feature can use another feature's socket without importing that feature's module.
- A toolbox is a plain struct handed to feature code. We don't use property wrappers, macros or the SwiftUI environment for this.
- Every toolbox has a logger and the intent dispatcher, and a feature adds the sockets it reads.
- A provider isn't built until something reads its socket.

## Why sockets are declared in Buck

- **Isolation.** A socket protocol builds as its own small module, so a feature can depend on `NoteStore` without importing Notes or a store implementation.
- **Queries.** `buck2 uquery` can say who provides a socket, who reads it and who handles an intent.
- **Graph checks.** Buck sees every provider and reader an app links, so it can reject a missing provider, a duplicate and a cycle before Swift compiles.

## What stays and what goes

Stays:

- Socket and intent constants in each feature's `sockets.bzl`. They are plain ids, and the feature's `hb_interface` says which Swift type each one is.
- `plugins = [...]` on `hb_feature`, `hb_service` and `hb_fake`, with `plugin(SOCKET, name = ...)` and `intent_handler(...)`.
- `hb_app` for the checks in `resolve.bzl` and the generated per-app `Assembly.swift`.

Goes:

- `toolbox(name, sockets = [...])` as its own target. The library lists its sockets directly.
- `socket_libraries`, `intent_library` and the `deps` on a socket definition. One interface module per feature replaces them.

## BUCK

```python
# features/notes/sockets.bzl
NOTE_STORE_SOCKET = "//features/notes:NoteStore"
CREATE_NOTE_INTENT = "//features/notes:CreateNoteIntent"
DELETE_NOTE_INTENT = "//features/notes:DeleteNoteIntent"
```

```python
# features/notes/BUCK
hb_interface(              # Interface/**/*.swift as //features/notes:interface, module NotesInterface
    sockets = {NOTE_STORE_SOCKET: single("NoteStore")},
    intents = {CREATE_NOTE_INTENT: "CreateNoteIntent", DELETE_NOTE_INTENT: "DeleteNoteIntent"},
    deps = ["//features/text:text"],
)

hb_feature(
    name = "notes",
    module_name = "NoteFeature",
    srcs = glob(["Private/**/*.swift"]),
    sockets = [NOTE_STORE_SOCKET],
    plugins = [
        intent_handler(CREATE_NOTE_INTENT, name = "CreateNoteHandler"),
        intent_handler(DELETE_NOTE_INTENT, name = "DeleteNoteHandler"),
        plugin(STARTUP_JOB_SOCKET, name = "PruneBlankNotes"),
    ],
)
```

```python
# features/storage/BUCK
hb_service(
    name = "file",
    module_name = "FileStorage",
    srcs = ["Private/FileNoteStore.swift"],
    plugins = [plugin(NOTE_STORE_SOCKET, name = "FileNoteStore")],
)
```

`intent_handler` names its intent, the same way `plugin` names its socket. Buck needs that to check handlers at build time.

## The toolbox

One generic struct, handwritten. The base fields are on the struct and a feature's sockets are its `Scope`. `scoped` is the only way to make a toolbox from another one, at every level.

```swift
// features/toolbox/Toolbox.swift
@dynamicMemberLookup
public struct Toolbox<Scope: Sendable>: Sendable {
    public let logger: Logger
    public let dispatcher: any IntentDispatcher
    public let scope: Scope

    public subscript<T>(dynamicMember path: KeyPath<Scope, T>) -> T {
        scope[keyPath: path]
    }

    public func scoped<Own: Sendable>(_ own: Own) -> Toolbox<Scoped<Scope, Own>>
}

extension Toolbox where Scope == AppScope {
    public func scoped<Own: Sendable>(_ own: Own) -> Toolbox<Own>
}
```

The assembly's base toolbox has the empty `AppScope`, so `app.scoped(NoteFeature.Sockets(...))` is a `Toolbox<Sockets>`. Scoping a feature's toolbox again keeps what it already has: `tools.scoped(EditorScope(note: note))` is a `Toolbox<Scoped<Sockets, EditorScope>>` that reads `tools.note`, `tools.noteStore` and `tools.logger`. A scope can't reuse a name from its parent, because the read would be ambiguous and not compile.

Handlers write `tools.noteStore.save(...)`, and a socket that isn't in the feature's `sockets` list doesn't compile. A feature only sees its own sockets, and only the assembly sees them all.

## The generated file

Each of `hb_feature`, `hb_service` and `hb_fake` writes `<Module>_Generated.swift` into the library's own module. It describes what the module reads and offers, and nothing in it decides what gets built.

| BUCK entry | Generated |
| --- | --- |
| `sockets = [NOTE_STORE_SOCKET]` | a `Sockets` struct with `noteStore`, and `typealias Tools = Toolbox<Sockets>` |
| `intent_handler(INTENT, name = ...)` | a line in `plugHandlers(into:tools:)` |
| `plugin(SOCKET, ...)` on a many socket | an element of `startupJobs(tools:) -> [any StartupJob]` |
| `plugin(SOCKET, ...)` on a single socket | `noteStore() -> any NoteStore` |

The function names come from the socket's `prop`.

```swift
// NoteFeature_Generated.swift
@_exported import Intents
@_exported import NoteStore
import StartupJob

public struct Sockets: Sendable {
    private let _noteStore: Lazy<any NoteStore>
    public var noteStore: any NoteStore { _noteStore.get() }
    public init(noteStore: Lazy<any NoteStore>) { _noteStore = noteStore }
}
public typealias Tools = Toolbox<Sockets>

public func plugHandlers(into router: some IntentPlugging, tools: Tools) {
    router.plug(CreateNoteIntent.self) { CreateNoteHandler(tools: tools) }
    router.plug(DeleteNoteIntent.self) { DeleteNoteHandler(tools: tools) }
}

public func startupJobs(tools: Tools) -> [any StartupJob] {
    [PruneBlankNotes(tools: tools)]
}
```

Intent structs and socket protocols stay handwritten in `Interface/`.

## The assembly

Generated by `hb_app`, one per app variant, from the same graph `resolve.bzl` checks. The variants differ in which module they call `noteStore()` on and whether they add `SampleData`.

```swift
// Assembly.swift, generated by //apps:preview
let router = IntentRouter()
let app = Toolbox(logger: Logger(subsystem: "dev.example.notes", category: "app"), dispatcher: router)
let noteStore = Lazy<any NoteStore> { MemoryStorage.noteStore() }
let noteFeatureTools = app.scoped(NoteFeature.Sockets(noteStore: noteStore))
let sampleDataTools = app.scoped(SampleData.Sockets(noteStore: noteStore))
let startupJobs = Lazy<[any StartupJob]> { NoteFeature.startupJobs(tools: noteFeatureTools) + SampleData.startupJobs(tools: sampleDataTools) }
NoteFeature.plugHandlers(into: router, tools: noteFeatureTools)
```

- Each socket is one `Lazy`, declared in `resolve` order, and every library that reads it gets the same one.
- Each library that takes tools gets one toolbox, declared before the first socket it fills.
- Every linked library's `plugHandlers` is called, so a linked handler can't be left out.

A per-feature struct that builds its own part was considered. A shared socket has no single owning feature and a many-socket is gathered from all of them, so the generator would still need the cross-feature order and a top-level file. A second generated struct makes sense per lifetime, like the sockets that only exist after login.

## Laziness

Our FactoryKit dependencies that have to be lazy today are mostly lazy for one of two reasons, and each gets a different answer.

**The provider is expensive or touches something at init**, like a database, a keychain read or a network client. The generated `Sockets` struct holds a `Lazy` box per socket, so the provider is built the first time a feature reads it.

```swift
// features/toolbox/Lazy.swift, handwritten
public final class Lazy<Value>: @unchecked Sendable {
    public init(_ make: @escaping () -> Value)
    public func get() -> Value   // built once on first call, behind a lock
}
```

The assembly makes one `Lazy` per socket and hands the same box to every feature that reads it, so they share one instance. `Lazy.get()` holds its lock while building, so a slow provider blocks other readers of that socket until it's done.

**The value doesn't exist at launch**, like a logged-in user, an auth session or a selected project. That's a toolbox created later, not a lazy socket. The login flow builds one when the value exists and hands it to the features behind login.

```swift
let sessionTools = app.scoped(SessionFeature.Sockets(user: Lazy { user }))
```

## Cycles

There are three kinds, and the design handles each differently.

- **Module cycles** can't happen. Socket protocols and intents build as their own small modules, so two features can depend on each other's interfaces without importing each other.
- **Intent cycles** don't block construction. Every toolbox gets the dispatcher up front and a handler is looked up when an intent is sent. A loop where A's handler sends to B and B's sends back to A is a runtime bug that the build doesn't catch.
- **Socket cycles** are rejected by design, and there's no escape hatch. Two providers that each need the other to exist first is a design problem, and the build failure names the cycle.

Buck checks the declared graph, where a provider in a library that lists socket X has an edge to X whether it reads X in `init` or later. A `Lazy` can therefore never be read while it's being built. The check also rejects cycles that laziness would have made work at runtime, which FactoryKit allows today.

The ways out of a socket cycle, in the order to try them:

1. Split the socket. Most cycles are A needing one small part of B, so that part becomes its own socket with its own provider and both depend on it.
2. Turn one direction into an intent. If B only needs to tell A something, B sends an intent and no longer holds an A.
3. Pass it as an argument. If A calls B and B needs something from A for that call, the method takes it as a parameter.
4. Merge them. If none of those work, A and B are one thing and should have one provider.

The FactoryKit cycles in the app today each need one of these when they move over, and the build lists which ones exist.

## Routing

Routing here means intent routing. There's no screen or path routing in this repo.

- `IntentDispatcher` is the sending side, with `send(_ intent:)`. It's a base field on every toolbox, and it's all a sender sees.
- `IntentHandler` is the receiving side, with an associated `Intent` type and `handle(_:)`.
- `IntentRouter` is the one implementation. It maps an intent type to a closure that builds the handler on first send.

```swift
// Intents module
public protocol IntentPlugging {
    func plug<I, H: IntentHandler<I>>(_ intent: I.Type, _ make: @escaping () -> H)
}
```

`IntentRouter` conforms to `IntentPlugging`, so a feature's generated `plugHandlers` doesn't depend on `Router`.

A sender calls `tools.dispatcher.send(CreateNoteIntent(body: draft))` and never learns which type handles it.

### Typing in Buck

`intent_handler(CREATE_NOTE_INTENT, name = "CreateNoteHandler")` says which intent a handler takes. That gives:

- `hb_app` fails the build when an intent the app links has no handler or has two. `IntentRouter` keeps its `precondition` for both as a backstop.
- A query for who handles an intent.
- A Swift check that BUCK is right, because the generated `plug(CreateNoteIntent.self) { CreateNoteHandler(...) }` only compiles if the handler's `Intent` matches.

### Intents build into the feature's interface

A feature's intent structs live in `Interface/` and build into the same module as its socket protocols and models, such as `NotesInterface`. A sender depends on that module and never on the feature's implementation.

The interface is what other features may depend on, so it holds only protocols, intents and the types in their signatures. A type a socket protocol mentions has to live there or in a lower module, because the implementation depends on the interface and not the other way around.

Reading one socket links the whole interface. An app that links it needs a handler for each of its intents, and a single socket only needs a plugin if some library the app links reads or fills it.

### Intents don't return values

`send` returns nothing and doesn't wait. A call that needs an answer is a socket, and an intent is for telling another feature that something should happen.

## Sockets that are one call

Every socket is a protocol, and protocol methods return whatever they like, so `tools.noteStore.all()` already returns `[Note]`.

A socket that is one function is a one-method protocol with `callAsFunction`, so it reads as a call and the generator doesn't need a second kind of socket.

```swift
// features/text/Public/WordCounter.swift
public protocol WordCounter: Sendable {
    func callAsFunction(_ text: String) -> Int
}

// in a feature
let count = tools.wordCounter(note.body)
```

## Many-sockets from feature code

The message composer wants every attachment composer the app links.

```python
# features/composer/sockets.bzl
ATTACHMENT_COMPOSER_SOCKET = "//features/composer:AttachmentComposer"

# features/composer/BUCK
hb_interface(sockets = {ATTACHMENT_COMPOSER_SOCKET: many("AttachmentComposer")})
hb_feature(name = "composer", sockets = [ATTACHMENT_COMPOSER_SOCKET], ...)

# features/files/BUCK
hb_service(name = "files", plugins = [plugin(ATTACHMENT_COMPOSER_SOCKET, name = "FileAttachmentComposer")], ...)
```

The composer's generated `Sockets` has `attachmentComposers: [any AttachmentComposer]`, and each provider module's generated file has `attachmentComposers(tools:)`. The assembly joins them.

```swift
// Assembly.swift, generated
let composers = Lazy<[any AttachmentComposer]> {
    Files.attachmentComposers(tools: filesTools) + Photos.attachmentComposers(tools: photosTools)
}
let composerTools = app.scoped(Composer.Sockets(attachmentComposers: composers))
```

```swift
// features/composer/Private/ComposerView.swift
List(tools.attachmentComposers.filter { $0.isEligible(for: draft) }, id: \.id) { composer in
    NavigationLink {
        composer.makeView { attachment in /* add to the draft */ }
    } label: {
        Label(composer.title, systemImage: composer.systemImage)
    }
}
```

## Eligibility

A provider is always linked at build time, and whether it shows up is a runtime answer.

When it depends on what the consumer is doing, the check goes on the protocol. The composer passes the draft in and filters, and SwiftUI re-runs the filter on each render.

```swift
@MainActor
public protocol AttachmentComposer {
    var id: String { get }
    var title: String { get }
    var systemImage: String { get }
    func isEligible(for draft: Draft) -> Bool
    func makeView(onAttach: @escaping (Attachment) -> Void) -> AnyView
}
```

When it depends on app-wide state like a flag, a permission or the platform, the earlier draft put a `gate` on the plugin. That isn't designed for this shape yet and is listed under open questions.

## Build-time checks

Buck, in `hb_app`:

- A single socket with no plugin, or with two.
- An intent with no handler, or with two.
- A socket cycle.
- A plugin in a library that lists its own socket.

Buck, from the macro a module is made with:

- A dependency on an implementation (`hb_feature`, `hb_service`, `hb_fake`) from anything but an app.
- An interface that depends on an implementation, or a library that depends on an interface.
- An intent handler in a service or fake.
- A fake linked by an app without `fakes = True`.

Swift, compiling the generated file and the assembly:

- A handler or plugin name in BUCK that doesn't exist.
- A handler whose `Intent` isn't the one BUCK says.

Not caught at build time:

- An intent loop between handlers.

Not checked: a module can import an interface whose sockets it doesn't list in `sockets`.

## Finding providers and consumers

A query target, `make who SOCKET=AttachmentComposer`, prints the libraries with a `plugin(...)` for the socket and the libraries that list it in `sockets`. The same works for an intent and its handler.

The generated files live in `buck-out`, so `make index` needs to keep surfacing them in Xcode and the README should say where they are.

## Considered: a `Sockets` runtime

An earlier draft kept `toolbox()` and generated both the toolbox and a per-app `Assembly.swift`. The toolbox was a set of getters over one runtime object, `Sockets`, which also replaced `IntentRouter`, and the assembly registered a closure per plugin with `sockets.provide(...)` and `sockets.handle(...)`.

It gets laziness and plugin gates from one place. We moved away from it because we want the toolbox to be a plain value passed around in code, built by a generated assembly that reads like one written by hand.

## Not doing now

- Runtime `plug` and `unplug`. What the generated assembly passes is the only provider.
- Dynamic frameworks. Everything is still statically linked, so "lazy" means deferred construction and not deferred loading.
- Intents that return a value or can be awaited.
- Screen and navigation routing.

## Open questions

- Plugin gates on many-sockets. A generated `attachmentComposers(tools:)` could check a gate on each call, and the `Lazy` around the joined array would then cache a stale answer.
- Order of a many-socket. The generated order is by plugin name now, and a `priority` on `plugin(...)` would keep it visible in BUCK.
- Main-actor sockets. Today's socket protocols are `Sendable`, and a socket that returns views needs `@MainActor`. The generator, `Lazy` and `Toolbox` have to handle both.
- Optional single sockets, for a provider that only some apps link.

## Prior art

Meta's [2023 post on the Facebook iOS architecture](https://engineering.fb.com/2023/02/06/ios/facebook-ios-app-architecture/) describes a similar split. Buck queries feed a generated per-app registry, a missing or duplicate plugin is a build-time error, and code is loaded on first use. Their listed costs are unfamiliar errors and generated registries that are hard to find.
