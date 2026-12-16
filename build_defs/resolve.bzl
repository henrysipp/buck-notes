def _snake(name):
    out = ""
    for i, c in enumerate(name.elems()):
        if i and c.isupper():
            out += "_"
        out += c.upper()
    return out

# NoteStore becomes NOTE_STORE_SOCKET, the name the BUCK files use.
def constant(socket):
    return _snake(socket["name"]) + "_SOCKET"

# Intent handlers are built last and sending is lazy, so only the sockets a library reads order construction.
def resolve(sockets, plugins, intents):
    filled = {s["id"]: [] for s in sockets}
    plugins = sorted(plugins, key = lambda p: p.id)
    handled = {}
    for p in [p for p in plugins if p.intent]:
        if p.intent["id"] in handled:
            fail("two handlers for {}: {} and {}".format(_snake(p.intent["name"]), handled[p.intent["id"]], p.id))
        handled[p.intent["id"]] = p.id
    for i in sorted(intents, key = lambda i: i["id"]):
        if i["id"] not in handled:
            fail("missing handler for {} ({})".format(_snake(i["name"]), i["id"]))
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
        ready = [id for id in pending if not any([need in pending for p in filled[id] for need in p.needs])]
        if not ready:
            fail("construction cycle: " + ", ".join([constant(s) for s in pending.values()]))
        for id in ready:
            ordered.append((pending.pop(id), filled[id]))
        if not pending:
            break
    return ordered, [p for p in plugins if not p.socket]
