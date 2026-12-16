import Intents
import PairInterface

public struct Receiver: IntentHandler {
    private let tools: Tools

    public init(tools: Tools) { self.tools = tools }

    public func handle(_ intent: PingIntent) {
        tools.dispatcher.send(PongIntent())
    }
}
