import EchoTools
import GreetingSocket

public struct Echo: Greeting {
    public let text: String

    public init(tools: EchoTools) {
        text = "echo " + tools.original.text
    }
}
