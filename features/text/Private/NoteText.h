#ifndef NOTES_TEXT_H
#define NOTES_TEXT_H

#include <stddef.h>
#include <stdint.h>

#pragma clang assume_nonnull begin

// Input bytes are borrowed for the duration of each call. Text that is not
// valid UTF-8 counts as empty.

size_t notes_text_word_count(const uint8_t *bytes, size_t count);

// A byte range inside the input.
typedef struct {
    size_t start;
    size_t count;
} NotesTextRange;

// The first line with visible text, without its surrounding whitespace.
NotesTextRange notes_text_title(const uint8_t *bytes, size_t count);

#pragma clang assume_nonnull end

#endif // NOTES_TEXT_H
