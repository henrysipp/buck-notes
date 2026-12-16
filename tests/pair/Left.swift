import Intents
import PairInterface

public struct Receiver: IntentHandler {
    public init() {}

    public func handle(_ intent: PongIntent) {
        print("pong")
    }
}
