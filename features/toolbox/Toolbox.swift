import Intents
import os

/// A feature's dependencies. `Scope` is the feature's generated `Sockets` struct, read as `tools.noteStore`.
@dynamicMemberLookup
public struct Toolbox<Scope: Sendable>: Sendable {
    public let logger: Logger
    public let dispatcher: any IntentDispatcher
    public let scope: Scope

    public init(logger: Logger, dispatcher: any IntentDispatcher, scope: Scope) {
        self.logger = logger
        self.dispatcher = dispatcher
        self.scope = scope
    }

    public subscript<Value>(dynamicMember path: KeyPath<Scope, Value>) -> Value {
        scope[keyPath: path]
    }

    /// This toolbox plus `own`. Everything already in it stays readable.
    public func scoped<Own: Sendable>(_ own: Own) -> Toolbox<Scoped<Scope, Own>> {
        Toolbox<Scoped<Scope, Own>>(logger: logger, dispatcher: dispatcher, scope: Scoped(parent: scope, own: own))
    }
}

/// A scope's own values on top of its parent's.
@dynamicMemberLookup
public struct Scoped<Parent: Sendable, Own: Sendable>: Sendable {
    let parent: Parent
    let own: Own

    public subscript<Value>(dynamicMember path: KeyPath<Own, Value>) -> Value {
        own[keyPath: path]
    }

    public subscript<Value>(dynamicMember path: KeyPath<Parent, Value>) -> Value {
        parent[keyPath: path]
    }
}

public struct AppScope: Sendable {
    public init() {}
}

extension Toolbox where Scope == AppScope {
    public init(logger: Logger, dispatcher: any IntentDispatcher) {
        self.init(logger: logger, dispatcher: dispatcher, scope: AppScope())
    }

    /// The app scope is empty, so a feature's toolbox holds only its own sockets.
    public func scoped<Own: Sendable>(_ own: Own) -> Toolbox<Own> {
        Toolbox<Own>(logger: logger, dispatcher: dispatcher, scope: own)
    }
}
