load("//build_defs:socket_defs.bzl", "intent", "socket")

NOTE_STORE_SOCKET = socket("NoteStore", "//features/notes", deps = ["//features/notes:models"])

CREATE_NOTE_INTENT = intent("CreateNoteIntent", "//features/notes")
DELETE_NOTE_INTENT = intent("DeleteNoteIntent", "//features/notes")

INTENTS = [CREATE_NOTE_INTENT, DELETE_NOTE_INTENT]

SOCKETS = [NOTE_STORE_SOCKET]
