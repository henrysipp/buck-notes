import Composition
import PairInterface

let assembly = Assembly()
precondition(assembly.greeting.text == "hello")
precondition(assembly.echo.text == "echo hello")
assembly.dispatcher.send(PingIntent())
