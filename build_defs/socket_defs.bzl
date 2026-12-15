def _lower(name):
    return name[:1].lower() + name[1:]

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
