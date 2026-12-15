load("//build_defs:socket_defs.bzl", "String", "intent_socket", "socket")

NOTE_STORE_SOCKET = socket("NoteStore", deps = ["//features/notes:models"])
STARTUP_JOB_SOCKET = socket("StartupJob", many = True)

CREATE_NOTE_SOCKET = intent_socket("CreateNote", body = String)
DELETE_NOTE_SOCKET = intent_socket("DeleteNote", id = String)

ALL_SOCKETS = [NOTE_STORE_SOCKET, STARTUP_JOB_SOCKET, CREATE_NOTE_SOCKET, DELETE_NOTE_SOCKET]
