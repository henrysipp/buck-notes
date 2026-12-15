import FirstSocket
import SecondSocket

public struct A: First {
    public init(second: any Second) {}
}

public struct B: Second {
    public init(first: any First) {}
}
