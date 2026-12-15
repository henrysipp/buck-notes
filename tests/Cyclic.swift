import FirstSocket
import FirstTools
import SecondSocket
import SecondTools

public struct A: First {
    public init(tools: SecondTools) {}
}

public struct B: Second {
    public init(tools: FirstTools) {}
}
