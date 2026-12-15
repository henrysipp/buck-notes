import Composition
import Intents

let assembly = Assembly()
precondition(assembly.original.text == "hello")
precondition(assembly.echo.text == "echo hello")
assembly.dispatcher.send(PingIntent())
