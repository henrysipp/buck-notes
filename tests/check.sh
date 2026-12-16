#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
b=.build/buck2

expect_failure() {
    if log=$("$b" build "$1" 2>&1); then
        echo "Unexpected success $1"; exit 1
    fi
    grep -Fq "$2" <<< "$log" || { echo "$log"; exit 1; }
    echo "PASS $1 rejected as expected ($2)"
}

"$b" run -c notes.sdk=macosx //tests:text
"$b" build //tests:text
echo "PASS Rust-backed library builds for macOS and the simulator"

# Switching SDKs must keep the two sets of Rust libraries in separate outputs.
mac_text=$("$b" cquery -c notes.sdk=macosx //features/text:text_ffi)
sim_text=$("$b" cquery //features/text:text_ffi)
[[ "$mac_text" != "$sim_text" ]] || { echo "Mac and simulator share a Rust configuration"; exit 1; }

"$b" run -c notes.sdk=macosx //tests:ping | grep -Fx pong
echo "PASS Reciprocal dispatch and a plugin built from another socket"

notes=$("$b" run -c notes.sdk=macosx //apps:cli_demo -- $'Call the plumber\nbefore Friday')
[[ "$notes" == $'Call the plumber (5 words)\nGroceries (6 words)\nTrip ideas (10 words)' ]] || { echo "Unexpected notes: $notes"; exit 1; }
echo "PASS Command-line client seeds and creates notes through the assembly"

tools=$("$b" build //tests:job_reader_generated --show-simple-output)
grep -Fq 'public var startupJobs: [any StartupJob]' "$tools"
"$b" build //tests:job_reader
echo "PASS Tools with a many socket compile, and scope again"

notes=$("$b" build //features/notes:notes_generated --show-simple-output)
grep -Fq 'public typealias Tools = Toolbox<Sockets>' "$notes"
grep -Fq 'router.plug(CreateNoteIntent.self) { CreateNoteHandler(tools: tools) }' "$notes"
grep -Fq 'PruneBlankNotes(tools: tools)' "$notes"
echo "PASS Notes gets its sockets, handlers and startup jobs generated"

assembly=$("$b" build //apps:preview_source --show-simple-output)
grep -Fq 'let noteStore = Lazy<any NoteStore> { MemoryStorage.noteStore() }' "$assembly"
grep -Fq 'let noteFeatureTools = app.scoped(NoteFeature.Sockets(noteStore: noteStore))' "$assembly"
grep -Fq 'let sampleDataTools = app.scoped(SampleData.Sockets(noteStore: noteStore))' "$assembly"
grep -Fq 'NoteFeature.plugHandlers(into: router, tools: noteFeatureTools)' "$assembly"
echo "PASS Preview assembly is generated and shares one store"

expect_failure //tests:missing_pair 'missing handler for PING_INTENT'
expect_failure //tests:duplicate_pair 'two handlers for PING_INTENT'
expect_failure //tests:missing_storage 'missing plugin for NOTE_STORE_SOCKET'
expect_failure //tests:two_stores 'two plugins for NOTE_STORE_SOCKET'
expect_failure //tests:cycle 'construction cycle'
expect_failure //tests:undefined_socket '//tests/sockets:Third is not defined by //tests/sockets:interface'
expect_failure //tests:own_socket 'cannot take a toolbox containing its own socket FIRST_SOCKET'

for variant in production preview; do
    provider=FileNoteStore; chosen=file; other=memory
    if [[ "$variant" == preview ]]; then provider=MemoryNoteStore; chosen=memory; other=file; fi

    mac=$("$b" build -c notes.sdk=macosx "//apps:${variant}_macos" --show-simple-output)
    executable=$(plutil -extract CFBundleExecutable raw "$mac/Contents/Info.plist")
    [[ -x "$mac/Contents/MacOS/$executable" ]]

    bundle=$("$b" build "//apps:${variant}_ios" --show-simple-output)
    [[ -x "$bundle/Notes" && -s "$bundle/Info.plist" ]]

    store=$("$b" build "//features/storage:${chosen}_generated" --show-simple-output)
    grep -Fq "$provider()" "$store"
    deps=$("$b" cquery "filter('^root//features/', deps(//apps:${variant}_app))" | awk '{print $1}')
    grep -Fxq 'root//features/text:text_ffi' <<< "$deps"
    if grep -Fxq "root//features/storage:$other" <<< "$deps"; then
        echo "The $variant app links the other store"; exit 1
    fi
    echo "PASS $variant bundles and injection"
done
