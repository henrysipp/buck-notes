import Foundation
import Intents

/// Keeps one handler per intent type and routes each sent intent to it.
public final class IntentRouter: IntentDispatcher, @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [ObjectIdentifier: @Sendable (Any) -> Void] = [:]

    public init() {}

    public func plug<Handler: IntentHandler>(_ handler: Handler) {
        let key = ObjectIdentifier(Handler.Intent.self)
        lock.withLock {
            precondition(routes[key] == nil, "Two handlers for \(Handler.Intent.self)")
            routes[key] = { handler.handle($0 as! Handler.Intent) }
        }
    }

    public func send<Intent: Sendable>(_ intent: Intent) {
        guard let route = lock.withLock({ routes[ObjectIdentifier(Intent.self)] }) else {
            preconditionFailure("No handler for \(Intent.self)")
        }
        route(intent)
    }
}
