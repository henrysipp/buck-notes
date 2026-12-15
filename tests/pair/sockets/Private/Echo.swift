import GreetingSocket

public struct Echo: Greeting {
    public let text: String

    public init(original: any Greeting) {
        text = "echo " + original.text
    }
}
