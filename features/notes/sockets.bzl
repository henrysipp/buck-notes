load("//build_defs:socket_defs.bzl", "socket")

NOTE_STORE_SOCKET = socket("NoteStore", "//features/notes", deps = ["//features/notes:models"])

SOCKETS = [NOTE_STORE_SOCKET]
