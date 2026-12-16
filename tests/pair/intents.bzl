load("//build_defs:socket_defs.bzl", "intent")

PACKAGE = "//tests/pair"

PING_INTENT = intent("PingIntent", PACKAGE)
PONG_INTENT = intent("PongIntent", PACKAGE)

INTENTS = [PING_INTENT, PONG_INTENT]
