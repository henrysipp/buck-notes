load(":resolve.bzl", "constant", "resolve")

INTENTS = "//features/intents:intents"
ROUTER = "//features/router:router"
TOOLBOX = "//features/toolbox:toolbox"

# What an app can learn from a dependency: the sockets and intents its interfaces define,
# the sockets its libraries read or fill, and the plugins they offer.
GraphInfo = provider(fields = ["defined", "sockets", "plugins", "intents"])

def _lower(name):
    return name[:1].lower() + name[1:]

def _swift_library(name, **kwargs):
    kwargs.setdefault("module_name", name)
    native.apple_library(name = name, preferred_linkage = "static", swift_version = "6", **kwargs)

def _collect(deps):
    defined = {}
    sockets = {}
    plugins = {}
    intents = {}
    for dep in deps:
        info = dep.get(GraphInfo)
        if info:
            defined.update(info.defined)
            sockets.update(info.sockets)
            plugins.update(info.plugins)
            intents.update(info.intents)
    return defined, sockets, plugins, intents

# Interfaces

# A socket or intent id is "<package>:<Name>", a constant in the package's sockets.bzl.
# The package's interface target says what Swift type it is.
def interface_of(id):
    return id.split(":")[0] + ":interface"

def _find(known, id):
    if id not in known:
        fail("{} is not defined by {}".format(id, interface_of(id)))
    return known[id]

# Exactly one plugin fills the socket.
def single(protocol):
    return struct(protocol = protocol, many = False)

# Every plugin is collected into an array.
def many(protocol):
    return struct(protocol = protocol, many = True)

def _interface(ctx):
    defined = {json.decode(s)["id"]: json.decode(s) for s in ctx.attrs.sockets}
    intents = {json.decode(i)["id"]: json.decode(i) for i in ctx.attrs.intents}
    return ctx.attrs.implementation.providers + [GraphInfo(defined = defined, sockets = {}, plugins = {}, intents = intents)]

_interface_rule = rule(impl = _interface, attrs = {
    "implementation": attrs.dep(),
    "sockets": attrs.list(attrs.string()),
    "intents": attrs.list(attrs.string()),
})

# The package's Interface/ folder as one module, <Folder>Interface. `sockets` maps each socket
# id to `single` or `many` of its protocol, and `intents` maps each intent id to its struct.
# An app that links it needs a handler for each intent.
def hb_interface(sockets = {}, intents = {}, srcs = None, module_name = None, deps = []):
    package = "//" + package_name()
    folder = package.split("/")[-1]
    module = module_name or folder[:1].upper() + folder[1:] + "Interface"
    for id in sockets.keys() + intents.keys():
        if not id.startswith(package + ":"):
            fail("{} is not defined in {}".format(id, package))
    _swift_library(
        name = "interface_swift",
        module_name = module,
        srcs = native.glob(["Interface/**/*.swift"]) if srcs == None else srcs,
        exported_deps = deps,
    )
    _interface_rule(
        name = "interface",
        implementation = ":interface_swift",
        sockets = [json.encode({
            "id": id,
            "name": id.split(":")[1],
            "prop": _lower(id.split(":")[1]) + ("s" if s.many else ""),
            "protocol": s.protocol,
            "module": module,
            "many": s.many,
        }) for id, s in sockets.items()],
        intents = [json.encode({"id": id, "name": id.split(":")[1], "type": t, "module": module}) for id, t in intents.items()],
    )

# Libraries

# `socket` and `intent` are ids.
def plugin(socket, name):
    return struct(socket = socket, intent = None, name = name)

# A type conforming to IntentHandler for `intent`. The library's generated plugHandlers plugs it into the app's router.
def intent_handler(intent, name):
    return struct(socket = None, intent = intent, name = name)

def _type(socket):
    typ = "any " + socket["protocol"]
    return "[" + typ + "]" if socket["many"] else typ

# <Module>_Generated.swift, compiled into the library's own module.
def _generated(ctx):
    defined, _, _, intents = _collect(ctx.attrs.interfaces)
    reads = [_find(defined, id) for id in ctx.attrs.sockets]
    tools = ctx.attrs.tools
    param = "tools: Tools" if tools else ""
    arg = "tools: tools" if tools else ""
    handlers = []
    offers = {}
    for wired, intent, symbol in ctx.attrs.plugins:
        if intent:
            handlers.append(struct(intent = _find(intents, intent), symbol = symbol))
            continue
        socket = _find(defined, wired)
        offers.setdefault(socket["prop"], struct(socket = socket, symbols = [])).symbols.append(symbol)

    # Feature code sees what it reads without importing it again.
    exported = {s["module"]: True for s in reads}
    if tools:
        exported["Toolkit"] = True
    if handlers:
        exported["Intents"] = True
    exported.update({h.intent["module"]: True for h in handlers})
    plain = {o.socket["module"]: True for o in offers.values()}
    lines = ["@_exported import " + m for m in sorted(exported)]
    lines.extend(["import " + m for m in sorted(plain) if m not in exported and m != ctx.attrs.module])

    if tools:
        lines.extend(["", "public struct Sockets: Sendable {"])
        for s in reads:
            lines.append("    private let _{}: Lazy<{}>".format(s["prop"], _type(s)))
            lines.append("    public var {0}: {1} {{ _{0}.get() }}".format(s["prop"], _type(s)))
        lines.append("    public init(" + ", ".join(["{}: Lazy<{}>".format(s["prop"], _type(s)) for s in reads]) + ") {")
        lines.extend(["        _{0} = {0}".format(s["prop"]) for s in reads])
        lines.extend(["    }", "}", "", "public typealias Tools = Toolbox<Sockets>"])

    if handlers:
        params = ["into router: some IntentPlugging"] + ([param] if tools else [])
        lines.extend(["", "public func plugHandlers(" + ", ".join(params) + ") {"])
        lines.extend(["    router.plug({}.self) {{ {}({}) }}".format(h.intent["type"], h.symbol, arg) for h in handlers])
        lines.append("}")

    for prop in sorted(offers):
        socket = offers[prop].socket
        values = ["{}({})".format(symbol, arg) for symbol in offers[prop].symbols]
        if socket["many"]:
            value = "[" + ", ".join(values) + "]"
        elif len(values) > 1:
            fail("two plugins for {} in {}".format(constant(socket), ctx.label.raw_target()))
        else:
            value = values[0]
        lines.extend(["", "public func {}({}) -> {} {{".format(prop, param, _type(socket)), "    " + value, "}"])

    return [DefaultInfo(default_output = ctx.actions.write(ctx.attrs.module + "_Generated.swift", "\n".join(lines) + "\n"))]

_generated_rule = rule(impl = _generated, attrs = {
    "module": attrs.string(),
    "tools": attrs.bool(),
    "sockets": attrs.list(attrs.string()),
    "plugins": attrs.list(attrs.tuple(attrs.string(), attrs.string(), attrs.string())),
    "interfaces": attrs.list(attrs.dep()),
})

def _library(ctx):
    impl = ctx.attrs.implementation
    defined, sockets, plugins, intents = _collect(ctx.attrs.deps)
    reads = [_find(defined, id) for id in ctx.attrs.sockets]
    needs = [s["id"] for s in reads]
    for s in reads:
        sockets[s["id"]] = s
    for wired, intent, symbol in ctx.attrs.plugins:
        socket = _find(defined, wired) if wired else None
        if socket:
            sockets[socket["id"]] = socket
            if socket["id"] in needs:
                fail("{} cannot take a toolbox containing its own socket {}".format(symbol, constant(socket)))
        id = "{} in {}".format(symbol, ctx.label.raw_target())
        plugins[id] = struct(
            id = id,
            socket = socket,
            intent = _find(intents, intent) if intent else None,
            needs = needs,
            module = ctx.attrs.module,
            tools = ctx.attrs.tools,
        )
    return impl.providers + [GraphInfo(defined = defined, sockets = sockets, plugins = plugins, intents = intents)]

_library_rule = rule(impl = _library, attrs = {
    "implementation": attrs.dep(),
    "module": attrs.string(),
    "tools": attrs.bool(),
    "plugins": attrs.list(attrs.tuple(attrs.string(), attrs.string(), attrs.string())),
    "sockets": attrs.list(attrs.string()),
    "deps": attrs.list(attrs.dep()),
})

# `sockets` lists the ids of what the library reads. Buck generates a `Sockets` struct with one lazy
# property per socket and `Tools = Toolbox<Sockets>`, and every plugin takes `init(tools:)`.
# Pass `sockets = []` for tools with only the logger and dispatcher. Without `sockets`
# there is no `Tools` and plugins take `init()`.
#
# Each plugin is a Swift type in this library. The generated file has one function per
# socket the library fills, named after the socket, and `plugHandlers` for its intent handlers.
def hb_apple_library(name, plugins = [], sockets = None, srcs = [], deps = [], exported_deps = [], **kwargs):
    tools = sockets != None
    reads = sockets or []
    interfaces = {interface_of(id): True for id in reads}
    wired = {dep: True for dep in exported_deps}
    for p in plugins:
        interfaces[interface_of(p.socket or p.intent)] = True
        if p.intent:
            wired[INTENTS] = True
    wired.update(interfaces)
    if tools:
        wired[TOOLBOX] = True
    kwargs.setdefault("module_name", name)
    srcs = list(srcs)
    entries = [(p.socket or "", p.intent or "", p.name) for p in plugins]
    if tools or plugins:
        _generated_rule(
            name = name + "_generated",
            module = kwargs["module_name"],
            tools = tools,
            sockets = reads,
            plugins = entries,
            interfaces = interfaces.keys(),
        )
        srcs.append(":" + name + "_generated")
    _swift_library(name = name + "_swift", srcs = srcs, deps = deps, exported_deps = wired.keys(), **kwargs)
    _library_rule(
        name = name,
        implementation = ":" + name + "_swift",
        module = kwargs["module_name"],
        tools = tools,
        plugins = entries,
        sockets = reads,
        deps = deps + wired.keys(),
    )

# Apps

# One plugin per library, in order. A library's generated function returns all of its plugins for a socket.
def _libraries(plugins):
    first = {}
    for p in plugins:
        first.setdefault(p.module, p)
    return first.values()

# The `tools:` argument for a library's generated functions. Its toolbox is declared once, before the first use.
def _tools(plugin, known, names, setup):
    if not plugin.tools:
        return []
    name = _lower(plugin.module) + "Tools"
    if name not in names:
        names[name] = plugin.module
        args = ["{0}: {0}".format(known[id]["prop"]) for id in plugin.needs]
        setup.append("        let {} = app.scoped({}.Sockets({}))".format(name, plugin.module, ", ".join(args)))
    return ["tools: " + name]

# Assembly.swift. Every socket is one Lazy that all of its readers share.
def _assembly(ctx):
    _, known, offered, intents = _collect(ctx.attrs.deps)
    sockets = [known[id] for id in sorted(known)]
    ordered, handlers = resolve(sockets, offered.values(), intents.values())
    imports = {m: True for m in ["Intents", "Router", "Toolkit", "os"]}
    imports.update({s["module"]: True for s in sockets})
    imports.update({p.module: True for p in offered.values()})
    names = {"app": "the app toolbox", "dispatcher": "the dispatcher", "router": "the router"}
    fields = []
    setup = [
        "        let router = IntentRouter()",
        "        let app = Toolbox(logger: Logger(subsystem: \"{}\", category: \"app\"), dispatcher: router)".format(ctx.attrs.subsystem),
    ]
    for socket, group in ordered:
        prop = socket["prop"]
        if names.setdefault(prop, socket["id"]) != socket["id"]:
            fail("conflicting names in assembly: {} and {}".format(names[prop], socket["id"]))
        calls = ["{}.{}({})".format(p.module, prop, ", ".join(_tools(p, known, names, setup))) for p in _libraries(group)]
        setup.append("        let {} = Lazy<{}> {{ {} }}".format(prop, _type(socket), " + ".join(calls) if calls else "[]"))
        fields.append("    private let _{}: Lazy<{}>".format(prop, _type(socket)))
        fields.append("    public var {0}: {1} {{ _{0}.get() }}".format(prop, _type(socket)))
    for p in _libraries(handlers):
        setup.append("        {}.plugHandlers({})".format(p.module, ", ".join(["into: router"] + _tools(p, known, names, setup))))
    setup.extend(["        _{0} = {0}".format(socket["prop"]) for socket, _ in ordered])
    lines = ["import " + m for m in sorted(imports)]
    lines.extend(["", "public final class Assembly {", "    public let dispatcher: any IntentDispatcher"])
    lines.extend(fields + ["", "    public init() {"] + setup + ["        dispatcher = router", "    }", "}"])
    return [DefaultInfo(default_output = ctx.actions.write("Assembly.swift", "\n".join(lines) + "\n"))]

_assembly_rule = rule(impl = _assembly, attrs = {
    "deps": attrs.list(attrs.dep()),
    "subsystem": attrs.string(),
})

# Checks what the app links and generates its `Assembly` as the `Composition` module. Every single
# socket has exactly one plugin, every intent has exactly one handler and no sockets need each
# other in a cycle. `subsystem` is the logger's.
def app_graph(name, deps, subsystem = "dev.example.notes"):
    _assembly_rule(name = name + "_source", deps = deps, subsystem = subsystem)
    _swift_library(name = name, module_name = "Composition", srcs = [":" + name + "_source"], exported_deps = deps + [INTENTS, ROUTER, TOOLBOX])

# Both clients use the same apple_binary with different SDKs and bundle layouts.
def _bundle(ctx):
    if ctx.attrs.platform == "macos":
        files = {"Contents/MacOS/NotesMac": ctx.attrs.binary, "Contents/Info.plist": ctx.attrs.plist}
        name, prefix = "NotesMac.app", "Contents/Resources/"
    else:
        files = {"Notes": ctx.attrs.binary, "Info.plist": ctx.attrs.plist}
        name, prefix = "Notes.app", ""
    for resource in ctx.attrs.resources:
        files[prefix + resource.short_path] = resource
    return [DefaultInfo(default_output = ctx.actions.copied_dir(name, files))]

client_bundle = rule(impl = _bundle, attrs = {
    "binary": attrs.source(),
    "platform": attrs.enum(["ios", "macos"]),
    "plist": attrs.source(),
    "resources": attrs.list(attrs.source(), default = []),
})
