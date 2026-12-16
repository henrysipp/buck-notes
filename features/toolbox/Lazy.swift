import Foundation

/// A socket's value, built the first time a feature reads it. Features that share a box share the value.
public final class Lazy<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var make: (() -> Value)?
    private var value: Value?

    public init(_ make: @escaping () -> Value) {
        self.make = make
    }

    public func get() -> Value {
        lock.withLock {
            if let value { return value }
            let built = make!()
            value = built
            make = nil
            return built
        }
    }
}
