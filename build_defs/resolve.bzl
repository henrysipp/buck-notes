# NoteStore becomes NOTE_STORE_SOCKET, the name the BUCK files use.
def constant(socket):
    out = ""
    for i, c in enumerate(socket["name"].elems()):
        if i and c.isupper():
            out += "_"
        out += c.upper()
    return out + "_SOCKET"

def _needs(plugin):
    return plugin.toolbox.sockets if plugin.toolbox else []

# Intent plugins are built last and sending is lazy, so only toolboxes order construction.
def resolve(sockets, plugins):
    known = {s["id"]: s for s in sockets}
    filled = {s["id"]: [] for s in sockets}
    for p in sorted(plugins, key = lambda p: p.id):
        id = p.socket["id"]
        if id not in known:
            fail("{} fills {}, which is not one of this app's sockets".format(p.id, constant(p.socket)))
        if filled[id] and not known[id]["many"]:
            fail("two plugins for {}: {} and {}".format(constant(p.socket), filled[id][0].id, p.id))
        filled[id].append(p)
        for need in _needs(p):
            if need not in known:
                fail("{} takes {}, which is not one of this app's sockets".format(p.id, need))
    for s in sockets:
        if not s["many"] and not filled[s["id"]]:
            fail("missing plugin for {} ({})".format(constant(s), s["id"]))
    pending = {s["id"]: s for s in sockets if s["kind"] == "socket"}
    ordered = []
    for _ in range(len(pending)):
        ready = [id for id in pending if not any([need in pending for p in filled[id] for need in _needs(p)])]
        if not ready:
            fail("construction cycle: " + ", ".join([constant(s) for s in pending.values()]))
        for id in ready:
            ordered.append((pending.pop(id), filled[id]))
        if not pending:
            break
    handlers = [(s, filled[s["id"]][0]) for s in sockets if s["kind"] == "intent"]
    return ordered, handlers
