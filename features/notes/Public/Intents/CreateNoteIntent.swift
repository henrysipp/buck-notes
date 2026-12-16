public struct CreateNoteIntent: Sendable {
    public let body: String

    public init(body: String) { self.body = body }
}
