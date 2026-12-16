load(":resolve.bzl", "constant", "resolve")

INTENTS = "//features/intents:intents"
ROUTER = "//features/router:router"
TOOLBOX = "//features/toolbox:toolbox"

# What an app can learn from a dependency: the sockets and intents it knows and the plugins it offers.
GraphInfo = provider(fields = ["sockets", "plugins", "intents"])

def _wire(socket):
    return json.encode({key: getattr(socket, key) for key in ["id", "name", "prop", "protocol", "module", "many"]})

def _wire_intent(intent):
    return json.encode({key: getattr(intent, key) for key in ["id", "name", "module"]})

def _lower(name):
    return name[:1].lower() + name[1:]

def _swift_library(name, **kwargs):
    kwargs.setdefault("module_name", name)
    native.apple_library(name = name, preferred_linkage = "static", swift_version = "6", **kwargs)

def _collect(deps):
    sockets = {}
    plugins = {}
    intents = {}
    for dep in deps:
        info = dep.get(GraphInfo)
        if info:
            sockets.update(info.sockets)
            plugins.update(info.plugins)
            intents.update(info.intents)
    return sockets, plugins, intents

# Sockets

def _sockets(ctx):
    sockets = {json.decode(s)["id"]: json.decode(s) for s in ctx.attrs.sockets}
    return ctx.attrs.implementation.providers + [GraphInfo(sockets = sockets, plugins = {}, intents = {})]

_sockets_rule = rule(impl = _sockets, attrs = {
    "implementation": attrs.dep(),
    "sockets": attrs.list(attrs.string()),
})

# One library per protocol in Public/.
def socket_libraries(sockets):
    package = "//" + package_name()
    for s in sockets:
        if s.package != package:
            fail("{} is not defined in {}".format(s.id, package))
        _swift_library(name = s.name + "_swift", module_name = s.module, srcs = ["Public/" + s.name + ".swift"], exported_deps = s.deps)
        _sockets_rule(name = s.name, implementation = ":" + s.name + "_swift", sockets = [_wire(s)])

# Intents

def _intents(ctx):
    intents = {json.decode(i)["id"]: json.decode(i) for i in ctx.attrs.intents}
    return ctx.attrs.implementation.providers + [GraphInfo(sockets = {}, plugins = {}, intents = intents)]

_intents_rule = rule(impl = _intents, attrs = {
    "implementation": attrs.dep(),
    "intents": attrs.list(attrs.string()),
})

# One library for the package's intent structs in Public/Intents/. An app that links it
# needs a handler for each of them.
def intent_library(intents):
    package = "//" + package_name()
    module = intents[0].module
    for i in intents:
        if i.package != package or i.module != module:
            fail("{} does not belong to {}:{}".format(i.id, package, module))
    _swift_library(name = module + "_swift", module_name = module, srcs = ["Public/Intents/" + i.name + ".swift" for i in intents])
    _intents_rule(name = module, implementation = ":" + module + "_swift", intents = [_wire_intent(i) for i in intents])

# Libraries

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
    reads = [json.decode(s) for s in ctx.attrs.sockets]
    tools = ctx.attrs.tools
    param = "tools: Tools" if tools else ""
    arg = "tools: tools" if tools else ""
    handlers = []
    offers = {}
    for wired, intent, symbol in ctx.attrs.plugins:
        if intent:
            handlers.append(struct(intent = json.decode(intent), symbol = symbol))
            continue
        socket = json.decode(wired)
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
        lines.extend(["    router.plug({}.self) {{ {}({}) }}".format(h.intent["name"], h.symbol, arg) for h in handlers])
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
})

def _library(ctx):
    impl = ctx.attrs.implementation
    sockets, plugins, intents = _collect(ctx.attrs.deps)
    reads = [json.decode(s) for s in ctx.attrs.sockets]
    needs = [s["id"] for s in reads]
    for s in reads:
        sockets[s["id"]] = s
    for wired, intent, symbol in ctx.attrs.plugins:
        socket = json.decode(wired) if wired else None
        if socket:
            sockets[socket["id"]] = socket
            if socket["id"] in needs:
                fail("{} cannot take a toolbox containing its own socket {}".format(symbol, constant(socket)))
        id = "{} in {}".format(symbol, ctx.label.raw_target())
        plugins[id] = struct(
            id = id,
            socket = socket,
            intent = json.decode(intent) if intent else None,
            needs = needs,
            module = ctx.attrs.module,
            tools = ctx.attrs.tools,
        )
    return impl.providers + [GraphInfo(sockets = sockets, plugins = plugins, intents = intents)]

_library_rule = rule(impl = _library, attrs = {
    "implementation": attrs.dep(),
    "module": attrs.string(),
    "tools": attrs.bool(),
    "plugins": attrs.list(attrs.tuple(attrs.string(), attrs.string(), attrs.string())),
    "sockets": attrs.list(attrs.string()),
    "deps": attrs.list(attrs.dep()),
})

# `sockets` lists what the library reads. Buck generates a `Sockets` struct with one lazy
# property per socket and `Tools = Toolbox<Sockets>`, and every plugin takes `init(tools:)`.
# Pass `sockets = []` for tools with only the logger and dispatcher. Without `sockets`
# there is no `Tools` and plugins take `init()`.
#
# Each plugin is a Swift type in this library. The generated file has one function per
# socket the library fills, named after the socket, and `plugHandlers` for its intent handlers.
def hb_apple_library(name, plugins = [], sockets = None, srcs = [], deps = [], exported_deps = [], **kwargs):
    tools = sockets != None
    reads = sockets or []
    wired = {dep: True for dep in exported_deps}
    for p in plugins:
        wired[p.socket.library if p.socket else INTENTS] = True
        if p.intent:
            wired[p.intent.library] = True
    for s in reads:
        wired[s.library] = True
    if tools:
        wired[TOOLBOX] = True
    kwargs.setdefault("module_name", name)
    srcs = list(srcs)
    entries = [(_wire(p.socket) if p.socket else "", _wire_intent(p.intent) if p.intent else "", p.name) for p in plugins]
    if tools or plugins:
        _generated_rule(
            name = name + "_generated",
            module = kwargs["module_name"],
            tools = tools,
            sockets = [_wire(s) for s in reads],
            plugins = entries,
        )
        srcs.append(":" + name + "_generated")
    _swift_library(name = name + "_swift", srcs = srcs, deps = deps, exported_deps = wired.keys(), **kwargs)
    _library_rule(
        name = name,
        implementation = ":" + name + "_swift",
        module = kwargs["module_name"],
        tools = tools,
        plugins = entries,
        sockets = [_wire(s) for s in reads],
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
    known, offered, intents = _collect(ctx.attrs.deps)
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
