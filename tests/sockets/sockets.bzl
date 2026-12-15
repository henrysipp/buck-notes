load("//build_defs:socket_defs.bzl", "socket")

PACKAGE = "//tests/sockets"

GREETING_SOCKET = socket("Greeting", PACKAGE)
ECHO_SOCKET = socket("Echo", PACKAGE)
FIRST_SOCKET = socket("First", PACKAGE)
SECOND_SOCKET = socket("Second", PACKAGE)

SOCKETS = [GREETING_SOCKET, ECHO_SOCKET, FIRST_SOCKET, SECOND_SOCKET]
