String = "String"

def _lower(name):
    return name[:1].lower() + name[1:]

# The protocol lives in <package>/<name>.swift and builds as <package>:<name>.
def socket(name, many = False, deps = [], package = "//sockets"):
    return struct(
        kind = "socket",
        id = package + ":" + name,
        name = name,
        package = package,
        many = many,
        prop = _lower(name) + ("s" if many else ""),
        protocol = name,
        module = name,
        library = package + ":" + name,
        deps = deps,
        fields = {},
    )

# Generates <name>Intent and the <name>Handling protocol its one plugin conforms to.
def intent_socket(name, package = "//sockets", **fields):
    return struct(
        kind = "intent",
        id = package + ":" + name,
        name = name,
        package = package,
        many = False,
        prop = _lower(name),
        protocol = name + "Handling",
        module = "Intents",
        library = package + ":Intents",
        deps = [],
        fields = fields,
    )
