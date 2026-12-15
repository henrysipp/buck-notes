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

# Intent handlers are built last and sending is lazy, so only toolboxes order construction.
def resolve(sockets, plugins):
    filled = {s["id"]: [] for s in sockets}
    plugins = sorted(plugins, key = lambda p: p.id)
    for p in [p for p in plugins if p.socket]:
        group = filled[p.socket["id"]]
        if group and not p.socket["many"]:
            fail("two plugins for {}: {} and {}".format(constant(p.socket), group[0].id, p.id))
        group.append(p)
    for s in sockets:
        if not s["many"] and not filled[s["id"]]:
            fail("missing plugin for {} ({})".format(constant(s), s["id"]))
    pending = {s["id"]: s for s in sockets}
    ordered = []
    for _ in range(len(pending)):
        ready = [id for id in pending if not any([need in pending for p in filled[id] for need in _needs(p)])]
        if not ready:
            fail("construction cycle: " + ", ".join([constant(s) for s in pending.values()]))
        for id in ready:
            ordered.append((pending.pop(id), filled[id]))
        if not pending:
            break
    return ordered, [p for p in plugins if not p.socket]
