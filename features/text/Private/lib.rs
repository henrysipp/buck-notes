use std::{slice, str};
use unicode_segmentation::UnicodeSegmentation;

#[repr(C)]
pub struct Range {
    start: usize,
    count: usize,
}

unsafe fn text<'a>(bytes: *const u8, count: usize) -> &'a str {
    str::from_utf8(unsafe { slice::from_raw_parts(bytes, count) }).unwrap_or("")
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn notes_text_word_count(bytes: *const u8, count: usize) -> usize {
    unsafe { text(bytes, count) }.unicode_words().count()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn notes_text_title(bytes: *const u8, count: usize) -> Range {
    let text = unsafe { text(bytes, count) };
    let title = text.lines().map(str::trim).find(|line| !line.is_empty());
    title.map_or(Range { start: 0, count: 0 }, |line| Range {
        start: line.as_ptr() as usize - text.as_ptr() as usize,
        count: line.len(),
    })
}
