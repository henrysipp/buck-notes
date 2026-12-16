import Foundation
import Intents

/// Keeps one handler per intent type, builds it on first send and routes each sent intent to it.
public final class IntentRouter: IntentDispatcher, IntentPlugging, @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [ObjectIdentifier: Route] = [:]

    public init() {}

    public func plug<I, H: IntentHandler<I>>(_ intent: I.Type, _ make: @escaping () -> H) {
        let key = ObjectIdentifier(I.self)
        let route = Route {
            let handler = make()
            return { handler.handle($0 as! I) }
        }
        lock.withLock {
            precondition(routes[key] == nil, "Two handlers for \(I.self)")
            routes[key] = route
        }
    }

    public func send<Intent: Sendable>(_ intent: Intent) {
        guard let route = lock.withLock({ routes[ObjectIdentifier(Intent.self)] }) else {
            preconditionFailure("No handler for \(Intent.self)")
        }
        route.handle(intent)
    }
}

private final class Route {
    private let lock = NSLock()
    private var make: (() -> (Any) -> Void)?
    private var built: ((Any) -> Void)?

    init(_ make: @escaping () -> (Any) -> Void) {
        self.make = make
    }

    func handle(_ intent: Any) {
        let handler = lock.withLock {
            if let built { return built }
            let handler = make!()
            built = handler
            make = nil
            return handler
        }
        handler(intent)
    }
}
