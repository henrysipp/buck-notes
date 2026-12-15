# Dispatch is lazy. Only socket constructors constrain initialization order.
def resolve(intents, bindings):
    handlers = {}
    providers = {}
    names = {"dispatcher": "Assembly.dispatcher"}
    for b in bindings:
        if b.kind == "handler":
            if b.target in handlers:
                fail("ambiguous handler for {}: {} and {}".format(b.target, handlers[b.target].id, b.id))
            handlers[b.target] = b
        else:
            other = names.setdefault(b.target.name, b.target)
            if other != b.target:
                fail("conflicting socket names: {} and {}".format(other, b.target))
            group = providers.setdefault(b.target, [])
            if group and not b.socket.multiple:
                fail("ambiguous provider for {}: {} and {}".format(b.target, group[0].id, b.id))
            group.append(b)
    for intent in intents:
        if intent.id not in handlers:
            fail("missing handler for " + str(intent.id))
    if len(handlers) != len(intents):
        fail("handler outside the selected intent catalog")
    for b in bindings:
        for socket in b.inputs:
            if socket not in providers:
                fail("missing provider for {} required by {}".format(socket, b.id))
    ordered = []
    for _ in range(len(providers)):
        ready = [key for key, group in providers.items() if not any([s in providers for b in group for s in b.inputs])]
        if not ready:
            fail("eager construction cycle: " + str(providers.keys()))
        for key in ready:
            ordered.append(sorted(providers.pop(key), key = lambda b: str(b.id)))
        if not providers:
            break
    return ordered, handlers
