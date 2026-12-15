import Intents

public enum Receiver {
    public static func handle(_ intent: PongIntent, dispatcher: IntentDispatcher) {
        print("pong")
    }
}
