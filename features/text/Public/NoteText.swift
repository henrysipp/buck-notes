/// Words as Unicode defines them, so "oat-milk" counts as two.
public func wordCount(of text: String) -> Int {
    withBytes(of: text) { notes_text_word_count($0.baseAddress!, $0.count) } ?? 0
}

/// The first line with visible text, or nil for a blank note.
public func title(of text: String) -> String? {
    let range = withBytes(of: text) { notes_text_title($0.baseAddress!, $0.count) }
    guard let range, range.count > 0 else { return nil }
    let utf8 = text.utf8
    let start = utf8.index(utf8.startIndex, offsetBy: range.start)
    return String(utf8[start..<utf8.index(start, offsetBy: range.count)])
}

// The header promises Rust a nonnull pointer, which an empty string lacks.
private func withBytes<T>(of text: String, _ body: (UnsafeBufferPointer<UInt8>) -> T) -> T? {
    var text = text
    return text.withUTF8 { $0.isEmpty ? nil : body($0) }
}
