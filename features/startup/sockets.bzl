load("//build_defs:socket_defs.bzl", "socket")

STARTUP_JOB_SOCKET = socket("StartupJob", "//features/startup", many = True)

SOCKETS = [STARTUP_JOB_SOCKET]
