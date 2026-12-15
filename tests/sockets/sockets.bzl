load("//build_defs:socket_defs.bzl", "intent_socket", "socket")

PACKAGE = "//tests/sockets"

GREETING_SOCKET = socket("Greeting", package = PACKAGE)
ECHO_SOCKET = socket("Echo", package = PACKAGE)
FIRST_SOCKET = socket("First", package = PACKAGE)
SECOND_SOCKET = socket("Second", package = PACKAGE)

PING_SOCKET = intent_socket("Ping", package = PACKAGE)
PONG_SOCKET = intent_socket("Pong", package = PACKAGE)

PAIR_SOCKETS = [GREETING_SOCKET, ECHO_SOCKET, PING_SOCKET, PONG_SOCKET]
CYCLE_SOCKETS = [FIRST_SOCKET, SECOND_SOCKET]
