import Echo
import EchoTools

public struct Repeater: Echo {
    public let text: String

    public init(tools: EchoTools) {
        text = "echo " + tools.greeting.text
    }
}
