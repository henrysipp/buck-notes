import Intents
import PairIntents
import PairTools

public struct Receiver: IntentHandler {
    private let tools: PairTools

    public init(tools: PairTools) { self.tools = tools }

    public func handle(_ intent: PingIntent) {
        tools.dispatcher.send(PongIntent())
    }
}
