# buck-notes

A Buck2 setup for Swift and Rust apps on Apple Silicon Macs, shown with a small notes app. Buck2 checks the app's dependency graph, generates each feature's socket code, compiles each module and links the iOS and macOS clients against the local Xcode install.

The build rules come from a larger private app. The notes app only exists to exercise them.

## Run

You need Xcode with an iOS 18+ simulator, Python 3.9+, `zstd` and [mise](https://mise.jdx.dev/). Run `mise install rust` once for the compiler and simulator standard library pinned in [mise.toml](mise.toml). The first build downloads a checksum-pinned Buck2 into `.build/`.

| Command | Result |
| --- | --- |
| `make ios` | Launch the app on the iPhone 18 Pro simulator. Pass `SIM=<name or UDID>` for another one |
| `make macos` | Build and launch the Mac app |
| `make cli NOTE="Call the plumber"` | Add a note to the sample notes and print the list |
| `make build` | Build the simulator app and print its path |
| `make test` | Run the Rust wrapper, dispatch, graph failure and bundle checks |
| `make deps` | List the features linked into the app |
| `make rust-deps` | Regenerate Buck targets after changing Rust dependencies |

`VARIANT=preview` builds the app that links the in-memory store and the sample notes.

## What's in here

| Path | Contents |
| --- | --- |
| [build_defs/toolchains](build_defs/toolchains/BUCK) | Apple, Swift and Rust toolchains that follow the SDK chosen with `-c notes.sdk=` |
| [build_defs/hb_defs.bzl](build_defs/hb_defs.bzl) | `hb_library`, `hb_interface`, `hb_feature`, `hb_service`, `hb_fake`, `hb_app`, `plugin`, `intent_handler` and the app bundle rule |
| [build_defs/resolve.bzl](build_defs/resolve.bzl) | Graph validation |
| [features/toolbox](features/toolbox/Toolbox.swift) | `Toolbox` and `Lazy`, the value every feature is handed |
| [features/intents](features/intents/BUCK) | The `IntentHandler`, `IntentDispatcher` and `IntentPlugging` protocols features use |
| [features/router](features/router/IntentRouter.swift) | The `IntentRouter` class each app's assembly creates |
| [third_party/rust](third_party/rust/BUCK) | Crates resolved by Cargo and turned into Buck targets by Reindeer |
| [features](features) | The notes app's modules |
| [tests](tests/check.sh) | Checks, including graphs that must fail |

## A feature with Swift and Rust

[features/text](features/text/BUCK) is a Swift `apple_library` backed by a private `rust_library`. [NoteText.swift](features/text/Public/NoteText.swift) calls [Rust](features/text/Private/lib.rs) through an [internal bridging header](features/text/Private/NoteText.h), and the Rust side uses a crate from `third_party/rust`. Both clients link it statically.

```python
rust_library(
    name = "text_ffi",
    srcs = ["Private/lib.rs"],
    deps = ["//third_party/rust:unicode-segmentation"],
    preferred_linkage = "static",
)

apple_library(
    name = "text",
    module_name = "NoteText",
    srcs = ["Public/NoteText.swift"],
    internal_bridging_header = "Private/NoteText.h",
    deps = [":text_ffi"],
    preferred_linkage = "static",
    swift_version = "6",
)
```

macOS, the simulator and physical devices each get their own [target platform](build_defs/BUCK), so switching SDKs keeps the Rust outputs for each one.

## Sockets

A socket is a point where an app decides what gets plugged in. Each feature names its sockets and intents as id constants in a `sockets.bzl` beside its BUCK file. [features/notes/sockets.bzl](features/notes/sockets.bzl):

```python
NOTE_STORE_SOCKET = "//features/notes:NoteStore"

CREATE_NOTE_INTENT = "//features/notes:CreateNoteIntent"
DELETE_NOTE_INTENT = "//features/notes:DeleteNoteIntent"
```

The feature's BUCK file says what each id is. [features/notes/BUCK](features/notes/BUCK):

```python
hb_interface(
    sockets = {NOTE_STORE_SOCKET: single("NoteStore")},
    intents = {
        CREATE_NOTE_INTENT: "CreateNoteIntent",
        DELETE_NOTE_INTENT: "DeleteNoteIntent",
    },
    deps = ["//features/text:text"],
)
```

`hb_interface` builds the package's `Interface/` folder as one module, here `NotesInterface` at `//features/notes:interface`. It holds the socket protocols, the intent structs and the types they mention, like [Note](features/notes/Interface/Note.swift). `single("NoteStore")` is a socket that takes exactly one plugin of that protocol. `many("StartupJob")`, as in [features/startup](features/startup/BUCK), collects every plugin into an array.

The folder that defines a socket owns it. Other features load the id from there, `load("//features/notes:sockets.bzl", "NOTE_STORE_SOCKET")`, and using it adds a dependency on that folder's interface and nothing else from the feature. An id that the interface doesn't map fails the build with `is not defined by //features/notes:interface`.

## Plugins

A plugin is a Swift type that fills a socket. A module lists its plugins:

```python
hb_fake(
    name = "memory",
    module_name = "MemoryStorage",
    srcs = ["Private/MemoryNoteStore.swift"],
    plugins = [plugin(NOTE_STORE_SOCKET, name = "MemoryNoteStore")],
)
```

`hb_feature`, `hb_service` and `hb_fake` wrap `apple_library`. Each adds the socket's interface to the module's dependencies, generates a function that builds the plugin, here `MemoryStorage.noteStore()`, and records the plugins on the target so `hb_app` can check them.

## Module kinds

The macro a module is made with decides what it can depend on and what can depend on it.

| Macro | Holds | Can depend on | Who can depend on it |
| --- | --- | --- | --- |
| `hb_library` | Plain code with no sockets or plugins, like [features/text](features/text/BUCK) | libraries | anything |
| `hb_interface` | A package's socket protocols, intents and shared types | interfaces, libraries | anything |
| `hb_feature` | A user-facing area. It reads and fills sockets and handles intents | interfaces, libraries | apps |
| `hb_service` | Stateful code with no UI, like storage. It reads and fills sockets | interfaces, libraries | apps |
| `hb_fake` | A stand-in for a service, like the memory store | interfaces, libraries | apps with `fakes = True` |
| `hb_app` | The generated assembly | anything | the app binary |

A feature, service or fake is an implementation, and only an app can depend on one. So a change inside an implementation can only rebuild that module, the app's assembly and the app. `make test` edits a private function in notes and checks that nothing else recompiles.

These fail during analysis, before any Swift compiles:

| Mistake | Error |
| --- | --- |
| Depending on another package's implementation | `` `root//features/storage:file` is not visible to `` |
| Depending on an implementation in the same package | `(service) cannot depend on ... (service)` |
| Depending on a module's `_swift` or `_generated` target | `which is part of another module` |
| An interface that depends on an implementation | `(interface) cannot depend on ... (service)` |
| A library that depends on an interface | `(library) cannot depend on ... (interface)` |
| An intent handler in a service or fake | `Only a feature handles intents` |
| A production app that links a fake | `links the fake //features/storage:memory` |

[features/PACKAGE](features/PACKAGE) makes any other target under `features/`, like a plain `apple_library`, visible only to apps.

## Toolboxes

A module lists the sockets its code reads. [features/notes/BUCK](features/notes/BUCK):

```python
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

Buck writes `NoteFeature_Generated.swift` into the library's own module:

```swift
@_exported import Intents
@_exported import NotesInterface
@_exported import Toolkit
import StartupInterface

public struct Sockets: Sendable {
    private let _noteStore: Lazy<any NoteStore>
    public var noteStore: any NoteStore { _noteStore.get() }
    public init(noteStore: Lazy<any NoteStore>) {
        _noteStore = noteStore
    }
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

[Toolbox](features/toolbox/Toolbox.swift) is one handwritten struct with a logger, the dispatcher and the feature's `Sockets`. Feature code reads all three from the same value:

```swift
public struct CreateNoteHandler: IntentHandler {
    private let tools: Tools

    public init(tools: Tools) { self.tools = tools }

    public func handle(_ intent: CreateNoteIntent) {
        tools.noteStore.save(Note(body: intent.body))
        tools.logger.debug("Created a note")
    }
}
```

- With `sockets = [...]`, every plugin in the library takes `init(tools:)`, and a socket that isn't listed has no property to read.
- With `sockets = []`, `Tools` has only the logger and dispatcher.
- Without `sockets`, there is no `Tools` and plugins take `init()`.

A socket is a [Lazy](features/toolbox/Lazy.swift) box, so its plugin is built the first time a feature reads it. Toolkit are `Sendable`, so socket protocols have to be too.

To see a library's generated file:

```bash
cat $(.build/buck2 build //features/notes:notes_generated --show-simple-output)
```

## Apps

`hb_app` generates each app variant's `Assembly.swift` from what the variant links and compiles it as the `Composition` module. [apps/BUCK](apps/BUCK):

```python
hb_app(name = "production", deps = COMMON + ["//features/storage:file"])
```

The assembly makes one `Lazy` per socket and passes the same one to every library that reads it, so they share one instance. It makes one toolbox per library and plugs every linked library's handlers. The preview app's `init`:

```swift
let router = IntentRouter()
let app = Toolbox(logger: Logger(subsystem: "dev.example.notes", category: "app"), dispatcher: router)
let noteStore = Lazy<any NoteStore> { MemoryStorage.noteStore() }
let noteFeatureTools = app.scoped(NoteFeature.Sockets(noteStore: noteStore))
let sampleDataTools = app.scoped(SampleData.Sockets(noteStore: noteStore))
let startupJobs = Lazy<[any StartupJob]> { NoteFeature.startupJobs(tools: noteFeatureTools) + SampleData.startupJobs(tools: sampleDataTools) }
NoteFeature.plugHandlers(into: router, tools: noteFeatureTools)
```

To see an app's generated assembly:

```bash
cat $(.build/buck2 build //apps:preview_source --show-simple-output)
```

The production app never compiles or links the memory store, because it doesn't depend on it. It couldn't if it tried, because the memory store is an `hb_fake` and only the preview app sets `fakes = True`.

`hb_app` also checks what the app links. These fail during analysis, before any Swift compiles:

| Mistake | Error |
| --- | --- |
| No plugin for a single socket | `missing plugin for NOTE_STORE_SOCKET` |
| Two plugins for a single socket | `two plugins for NOTE_STORE_SOCKET` |
| No handler for an intent the app links | `missing handler for CREATE_NOTE_INTENT` |
| Two handlers for one intent | `two handlers for CREATE_NOTE_INTENT` |
| Libraries that read each other's sockets | `construction cycle` |
| A plugin in a library that reads the plugin's own socket | `cannot take a toolbox containing its own socket` |

## Intents

An intent is a plain Swift struct in a feature's `Interface/` folder, such as [CreateNoteIntent](features/notes/Interface/CreateNoteIntent.swift). The feature's `sockets.bzl` has an id for each one, and its `hb_interface` maps the id to the struct. An app that links the interface needs a handler for each of its intents.

A handler is a type that conforms to `IntentHandler`, listed with `intent_handler(CREATE_NOTE_INTENT, name = "CreateNoteHandler")`. The generated `plugHandlers` only compiles if the handler's `Intent` is the one BUCK names.

Code sends with `tools.dispatcher.send(CreateNoteIntent(body: "..."))`. A sender depends on the feature's interface and never on the handler.

- [features/intents](features/intents/BUCK) has the `IntentHandler`, `IntentDispatcher` and `IntentPlugging` protocols. This is all a feature sees.
- [features/router](features/router/IntentRouter.swift) has `IntentRouter`, which keeps one handler per intent type and builds it the first time the intent is sent. Only an app's assembly depends on it.

Two handlers can send to each other, because a handler is looked up when an intent is sent.

## Native Apple build

- [prelude.sh](build_defs/prelude.sh) expands the pinned Buck2 prelude into `.build/apple/` and records the Xcode version and SDK paths. Buck 2026-12-01 dereferences an ad-hoc signer the open-source release leaves unset, so the script makes that provider field optional in the local copy.
- The [local toolchain](build_defs/toolchains/apple.bzl) calls the selected Xcode through `xcrun`. After changing Xcode, run `bash build_defs/prelude.sh` and `.build/buck2 clean`.
- The default SDK is the arm64 simulator. Use `-c notes.sdk=macosx` or `-c notes.sdk=iphoneos` for the others.
- This covers local builds only. It doesn't do signing, archives, asset catalogs or remote execution.

## Rust dependencies

Edit [Cargo.toml](third_party/rust/Cargo.toml) and run `make rust-deps`. Reindeer resolves the crates with Cargo and writes [third_party/rust/BUCK](third_party/rust/BUCK). Commit the manifest, lockfile and generated file together. Normal builds fetch the checksum-pinned crates through Buck.
