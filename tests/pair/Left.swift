import Intents
import PairIntents

public struct Receiver: IntentHandler {
    public init() {}

    public func handle(_ intent: PongIntent) {
        print("pong")
    }
}
