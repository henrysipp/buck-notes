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

`VARIANT=preview` swaps the JSON file store for an in-memory one and adds sample notes.

## What's in here

| Path | Contents |
| --- | --- |
| [build_defs/toolchains](build_defs/toolchains/BUCK) | Apple, Swift and Rust toolchains that follow the SDK chosen with `-c notes.sdk=` |
| [build_defs/wiring.bzl](build_defs/wiring.bzl) | `swift_protocol`, `socket`, `toolbox`, `intent`, `handles_intent`, `provides_socket`, `app_graph` and the app bundle rule |
| [build_defs/resolve.bzl](build_defs/resolve.bzl) | Graph validation and provider ordering |
| [build_defs/catalog.py](build_defs/catalog.py) | Finds intents and registrations with `buck2 uquery` before each build |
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

A `swift_protocol` compiles one protocol into its own module. A `socket` names a dependency that the generated `Assembly` supplies.

```python
swift_protocol(name = "NoteStore", src = "Public/NoteStore.swift", deps = [":models"])
socket(name = "noteStore", contract = ":NoteStore")
```

Providers register beside their library, and `variants` limits a registration to the named app graphs. `multiple = True` on a socket collects every provider into an array, as in [startupJobs](features/startup/BUCK).

```python
provides_socket(
    socket = "//features/notes:noteStore",
    implementation = ":memory",
    provider = "MemoryNoteStore",
    variants = ["preview", "cli"],
)
```

## Toolboxes

A `toolbox` names the sockets a feature's code may use, and Buck generates a Swift struct with one property per socket.

```python
toolbox(name = "NoteTools", sockets = [":noteStore"], visibility = ["PUBLIC"])

provides_socket(
    socket = "//features/startup:startupJobs",
    implementation = ":maintenance",
    provider = "PruneBlankNotes",
    toolbox = ":NoteTools",
)
```

```swift
import NoteTools

public struct PruneBlankNotes: StartupJob {
    public init(tools: NoteTools) { store = tools.noteStore }
}
```

A registration with a toolbox gets it as `tools:` in its initializer or `handle`. A registration without one takes no sockets, and depending on a socket or protocol directly only makes the type importable. The library depends on the toolbox target, which exports its sockets' protocols.

The assembly builds each toolbox once, after the providers for all of its sockets. A registration needs every socket in its toolbox, so keep a provider's toolbox free of sockets that depend back on it. A provider also can't take a toolbox that contains its own socket.

[apps/BUCK](apps/BUCK) creates one graph per variant. Buck filters registrations before creating dependencies, so the production app never compiles or links the memory store. A graph with a missing provider, two providers for a single socket or a constructor cycle fails during analysis, before any Swift compiles.

## Intents

`intent(name = "CreateNote", fields = {"body": "String"})` generates a `CreateNoteIntent` struct and a `send` overload on `IntentDispatcher`. Senders depend on `//features:all` and need no dependency on the receiver.

```python
handles_intent(
    intent = ":CreateNote",
    implementation = ":handlers",
    handler = "CreateNoteHandler",
    toolbox = ":NoteTools",
)
```

The handler is a public static `handle` that takes the intent, the dispatcher and its toolbox if it has one. See [NoteHandlers.swift](features/notes/Private/NoteHandlers.swift). Each intent needs exactly one handler per variant.

Recursive queries only work from the command line, so Make runs [catalog discovery](build_defs/catalog.py) first and writes the labels to `.build/intents.conf`. Run `make catalog` after changing intents or registrations if you call `.build/buck2` directly.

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
