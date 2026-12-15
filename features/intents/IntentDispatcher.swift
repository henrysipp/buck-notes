/// Sends an intent to its handler. The sender never learns who that is.
public protocol IntentDispatcher: Sendable {
    func send<Intent: Sendable>(_ intent: Intent)
}
