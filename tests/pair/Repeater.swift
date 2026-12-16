import SocketsInterface

public struct Repeater: Echo {
    public let text: String

    public init(tools: Tools) {
        text = "echo " + tools.greeting.text
    }
}
