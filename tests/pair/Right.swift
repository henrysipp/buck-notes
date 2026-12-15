import Intents

public enum Receiver {
    public static func handle(_ intent: PingIntent, dispatcher: IntentDispatcher) {
        dispatcher.send(PongIntent())
    }
}
