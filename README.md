# buck-notes

A Buck2 setup for Swift and Rust apps on Apple Silicon Macs, shown with a small notes app. Buck2 checks the app's dependency graph, generates the Swift that wires features together, compiles each module and links the iOS and macOS clients against the local Xcode install.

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
| [build_defs/socket_defs.bzl](build_defs/socket_defs.bzl) | `socket` and `intent_socket`, which define the constants |
| [build_defs/hb_defs.bzl](build_defs/hb_defs.bzl) | `hb_apple_library`, `plugin`, `toolbox`, `socket_libraries`, `app_graph` and the app bundle rule |
| [build_defs/resolve.bzl](build_defs/resolve.bzl) | Graph validation and construction order |
| [sockets](sockets/sockets.bzl) | The app's socket constants and their protocols |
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
    visibility = ["root//features/notes:", "root//tests:"],
)
```

macOS, the simulator and physical devices each get their own [target platform](build_defs/BUCK), so switching SDKs keeps the Rust outputs for each one.

## Sockets

A socket is a point where an app decides what gets plugged in. Sockets are constants in [sockets/sockets.bzl](sockets/sockets.bzl), outside every feature.

```python
NOTE_STORE_SOCKET = socket("NoteStore", deps = ["//features/notes:models"])
STARTUP_JOB_SOCKET = socket("StartupJob", many = True)

CREATE_NOTE_SOCKET = intent_socket("CreateNote", body = String)
DELETE_NOTE_SOCKET = intent_socket("DeleteNote", id = String)

ALL_SOCKETS = [NOTE_STORE_SOCKET, STARTUP_JOB_SOCKET, CREATE_NOTE_SOCKET, DELETE_NOTE_SOCKET]
```

`socket("NoteStore")` is the protocol in [sockets/NoteStore.swift](sockets/NoteStore.swift), built as the module `NoteStore`. A single socket takes exactly one plugin. A `many` socket collects every plugin into an array. [sockets/BUCK](sockets/BUCK) turns the list into one library per protocol with `socket_libraries(ALL_SOCKETS)`.

## Plugins

A plugin is a Swift type that fills a socket. A library lists its plugins:

```python
hb_apple_library(
    name = "memory",
    module_name = "MemoryStorage",
    srcs = ["Private/MemoryNoteStore.swift"],
    plugins = [plugin(NOTE_STORE_SOCKET, name = "MemoryNoteStore")],
    visibility = ["//apps:", "//tests:"],
)
```

`hb_apple_library` wraps `apple_library`. It adds the socket's protocol to the library's dependencies and records the plugins on the target, so an app that depends on the library gets them. Plugins also carry through one `hb_apple_library` depending on another, but not through a plain `apple_library`.

## Apps

What an app links decides what fills each socket. [apps/BUCK](apps/BUCK):

```python
COMMON = ["//features/notes:notes"]

app_graph(name = "production", deps = COMMON + ["//features/storage:file"])

app_graph(name = "preview", deps = COMMON + [
    "//features/samples:samples",
    "//features/storage:memory",
])
```

`app_graph` collects the plugins of its deps and generates an `Assembly` class with one property per socket. The production app never compiles or links the memory store, because it doesn't depend on it.

These fail during analysis, before any Swift compiles:

| Mistake | Error |
| --- | --- |
| No plugin for a single socket or an intent | `missing plugin for NOTE_STORE_SOCKET` |
| Two plugins for a single socket or an intent | `two plugins for NOTE_STORE_SOCKET` |
| Plugins whose toolboxes need each other's sockets | `construction cycle` |
| A plugin for a socket the app doesn't list | `not one of this app's sockets` |
| A plugin whose toolbox holds its own socket | `cannot take a toolbox containing its own socket` |

An app checks against `ALL_SOCKETS` unless you pass `sockets = [...]`, as the [test graphs](tests/BUCK) do.

## Toolboxes

A `toolbox` names the sockets a library's plugins may use. Buck generates a Swift struct with one property per socket, plus the intent dispatcher.

```python
toolbox(name = "NoteTools", sockets = [NOTE_STORE_SOCKET], visibility = ["PUBLIC"])

hb_apple_library(
    name = "notes",
    module_name = "NoteFeature",
    srcs = glob(["Private/**/*.swift"]),
    toolbox = ":NoteTools",
    plugins = [
        plugin(CREATE_NOTE_SOCKET, name = "CreateNoteHandler"),
        plugin(DELETE_NOTE_SOCKET, name = "DeleteNoteHandler"),
        plugin(STARTUP_JOB_SOCKET, name = "PruneBlankNotes"),
    ],
)
```

Every plugin in a library with a toolbox takes `init(tools:)`. A plugin in a library without one takes `init()`.

```swift
import NoteTools
import StartupJob

public struct PruneBlankNotes: StartupJob {
    private let tools: NoteTools

    public init(tools: NoteTools) { self.tools = tools }
}
```

The assembly builds each toolbox once, after the plugins for all of its sockets, and hands the same value to every plugin that names it. Toolboxes are `Sendable`, so socket protocols have to be too.

## Intents

`intent_socket("CreateNote", body = String)` generates a `CreateNoteIntent` struct, a `CreateNoteHandling` protocol and a `send` overload on `IntentDispatcher`, all in the `Intents` module. The handler is the socket's one plugin. See [CreateNoteHandler.swift](features/notes/Private/Handlers/CreateNoteHandler.swift).

```swift
public struct CreateNoteHandler: CreateNoteHandling {
    private let tools: NoteTools

    public init(tools: NoteTools) { self.tools = tools }

    public func handle(_ intent: CreateNoteIntent) {
        tools.noteStore.save(Note(body: intent.body))
    }
}
```

Code sends with `tools.dispatcher.send(CreateNoteIntent(body: "..."))` and needs no dependency on the receiver. Handlers register with the dispatcher after everything else is built, so two handlers can send to each other without that being a cycle.

To see the generated wiring:

```bash
cat $(.build/buck2 build //apps:preview_source --show-simple-output)
```

## Native Apple build

- [prelude.sh](build_defs/prelude.sh) expands the pinned Buck2 prelude into `.build/apple/` and records the Xcode version and SDK paths. Buck 2026-12-01 dereferences an ad-hoc signer the open-source release leaves unset, so the script makes that provider field optional in the local copy.
- The [local toolchain](build_defs/toolchains/apple.bzl) calls the selected Xcode through `xcrun`. After changing Xcode, run `bash build_defs/prelude.sh` and `.build/buck2 clean`.
- The default SDK is the arm64 simulator. Use `-c notes.sdk=macosx` or `-c notes.sdk=iphoneos` for the others.
- This covers local builds only. It doesn't do signing, archives, asset catalogs or remote execution.

## Rust dependencies

Edit [Cargo.toml](third_party/rust/Cargo.toml) and run `make rust-deps`. Reindeer resolves the crates with Cargo and writes [third_party/rust/BUCK](third_party/rust/BUCK). Commit the manifest, lockfile and generated file together. Normal builds fetch the checksum-pinned crates through Buck.
