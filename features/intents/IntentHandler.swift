/// The one type in an app that handles `Intent`.
public protocol IntentHandler<Intent>: Sendable {
    associatedtype Intent: Sendable
    func handle(_ intent: Intent)
}
