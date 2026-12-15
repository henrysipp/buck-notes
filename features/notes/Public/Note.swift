import Foundation
import NoteText

public struct Note: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var body: String
    public var modified: Date

    public init(id: UUID = UUID(), body: String, modified: Date = Date()) {
        self.id = id
        self.body = body
        self.modified = modified
    }

    public var title: String { NoteText.title(of: body) ?? "New Note" }
    public var wordCount: Int { NoteText.wordCount(of: body) }
    public var isBlank: Bool { NoteText.title(of: body) == nil }
}
