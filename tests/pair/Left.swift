import Intents

public struct Receiver: PongHandling {
    public init() {}

    public func handle(_ intent: PongIntent) {
        print("pong")
    }
}
