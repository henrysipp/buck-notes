def _lower(name):
    return name[:1].lower() + name[1:]

# The struct lives in <package>/Public/Intents/<name>.swift. A package's intents build as one
# library, <package>:<Folder>Intents.
def intent(name, package, module = None):
    folder = package.split("/")[-1]
    module = module or folder[:1].upper() + folder[1:] + "Intents"
    return struct(id = package + ":" + name, name = name, package = package, module = module, library = package + ":" + module)

# The protocol lives in <package>/Public/<name>.swift and builds as <package>:<name>.
def socket(name, package, many = False, deps = []):
    return struct(
        id = package + ":" + name,
        name = name,
        package = package,
        many = many,
        prop = _lower(name) + ("s" if many else ""),
        protocol = name,
        module = name,
        library = package + ":" + name,
        deps = deps,
    )
