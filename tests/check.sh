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

expect_trap() {
    if log=$("$b" run -c notes.sdk=macosx "$1" 2>&1); then
        echo "Unexpected success $1"; exit 1
    fi
    grep -Fq "$2" <<< "$log" || { echo "$log"; exit 1; }
    echo "PASS $1 trapped as expected ($2)"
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

tools=$("$b" build //tests:JobTools_source --show-simple-output)
grep -Fq 'public let startupJobs: [any StartupJob]' "$tools"
"$b" build //tests:JobTools
echo "PASS Toolbox with a many socket compiles"

expect_trap //tests:ping_missing 'No handler for PingIntent'
expect_trap //tests:ping_duplicate 'Two handlers for PingIntent'
expect_failure //tests:missing_storage 'missing plugin for NOTE_STORE_SOCKET'
expect_failure //tests:two_stores 'two plugins for NOTE_STORE_SOCKET'
expect_failure //tests:cycle 'construction cycle'
expect_failure //tests:own_socket 'cannot take a toolbox containing its own socket FIRST_SOCKET'
expect_failure //tests/bypass:bypass 'not visible'

for variant in production preview; do
    provider=FileNoteStore; other=memory
    if [[ "$variant" == preview ]]; then provider=MemoryNoteStore; other=file; fi

    mac=$("$b" build -c notes.sdk=macosx "//apps:${variant}_macos" --show-simple-output)
    executable=$(plutil -extract CFBundleExecutable raw "$mac/Contents/Info.plist")
    [[ -x "$mac/Contents/MacOS/$executable" ]]

    bundle=$("$b" build "//apps:${variant}_ios" --show-simple-output)
    [[ -x "$bundle/Notes" && -s "$bundle/Info.plist" ]]

    assembly=$("$b" build "//apps:${variant}_source" --show-simple-output)
    grep -Fq "$provider()" "$assembly"
    grep -Fq 'let noteTools = NoteTools(noteStore: noteStore, dispatcher: router)' "$assembly"
    grep -Fq 'router.plug(NoteFeature.CreateNoteHandler(tools: noteTools))' "$assembly"
    grep -Fq 'PruneBlankNotes(tools: noteTools)' "$assembly"
    deps=$("$b" cquery "filter('^root//features/', deps(//apps:${variant}_app))" | awk '{print $1}')
    grep -Fxq 'root//features/text:text_ffi' <<< "$deps"
    if grep -Fxq "root//features/storage:$other" <<< "$deps"; then
        echo "The $variant app links the other store"; exit 1
    fi
    echo "PASS $variant bundles and injection"
done
