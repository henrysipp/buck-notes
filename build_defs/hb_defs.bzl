load(":resolve.bzl", "constant", "resolve")

INTENTS = "//features/intents:intents"
ROUTER = "//features/router:router"
TOOLBOX = "//features/toolbox:toolbox"

# What an app can learn from a dependency: the sockets and intents its interfaces define,
# the sockets its libraries read or fill, and the plugins they offer.
GraphInfo = provider(fields = ["defined", "sockets", "plugins", "intents"])

# Which macro made a target: library, interface, feature, service or fake.
ModuleInfo = provider(fields = ["kind"])

IMPLEMENTATIONS = ["feature", "service", "fake"]

# What each kind of module cannot depend on directly. Implementations reach each other
# through sockets and intents, and a library stays below everything else.
FORBIDDEN = {
    "library": ["interface"] + IMPLEMENTATIONS,
    "interface": IMPLEMENTATIONS,
    "feature": IMPLEMENTATIONS,
    "service": IMPLEMENTATIONS,
    "fake": IMPLEMENTATIONS,
}

# Only these can depend on an implementation.
LINKERS = ["//apps/...", "//tests:"]

def _own_package():
    return ["//{}:".format(package_name())]

def _check_deps(ctx, kind):
    for dep in ctx.attrs.deps:
        info = dep.get(ModuleInfo)
        if info and info.kind in FORBIDDEN[kind]:
            fail("{} ({}) cannot depend on {} ({})".format(ctx.label.raw_target(), kind, dep.label.raw_target(), info.kind))
        hidden = dep.label.name.endswith("_swift") or dep.label.name.endswith("_generated")
        if not info and hidden and dep.label.package == ctx.label.package:
            fail("{} cannot depend on {}, which is part of another module".format(ctx.label.raw_target(), dep.label.raw_target()))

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

# Libraries

def _plain(ctx):
    _check_deps(ctx, "library")
    return ctx.attrs.implementation.providers + [ModuleInfo(kind = "library")]

_plain_rule = rule(impl = _plain, attrs = {
    "implementation": attrs.dep(),
    "deps": attrs.list(attrs.dep()),
})

# Plain code that anything can import. It reads no sockets, offers no plugins and can only
# depend on other libraries.
def hb_library(name, deps = [], exported_deps = [], **kwargs):
    _swift_library(name = name + "_swift", deps = deps, exported_deps = exported_deps, visibility = _own_package(), **kwargs)
    _plain_rule(name = name, implementation = ":" + name + "_swift", deps = deps + exported_deps, visibility = ["PUBLIC"])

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
    _check_deps(ctx, "interface")
    return ctx.attrs.implementation.providers + [
        GraphInfo(defined = defined, sockets = {}, plugins = {}, intents = intents),
        ModuleInfo(kind = "interface"),
    ]

_interface_rule = rule(impl = _interface, attrs = {
    "implementation": attrs.dep(),
    "sockets": attrs.list(attrs.string()),
    "intents": attrs.list(attrs.string()),
    "deps": attrs.list(attrs.dep()),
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
        visibility = _own_package(),
    )
    _interface_rule(
        name = "interface",
        implementation = ":interface_swift",
        deps = deps,
        visibility = ["PUBLIC"],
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

# Implementations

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
    kind = ctx.attrs.kind
    _check_deps(ctx, kind)
    defined, sockets, plugins, intents = _collect(ctx.attrs.deps)
    reads = [_find(defined, id) for id in ctx.attrs.sockets]
    needs = [s["id"] for s in reads]
    for s in reads:
        sockets[s["id"]] = s
    for wired, intent, symbol in ctx.attrs.plugins:
        socket = _find(defined, wired) if wired else None
        if intent and kind != "feature":
            fail("{} is a {} and cannot handle {}. Only a feature handles intents".format(ctx.label.raw_target(), kind, intent))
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
            kind = kind,
            library = ctx.label.raw_target(),
        )
    return impl.providers + [
        GraphInfo(defined = defined, sockets = sockets, plugins = plugins, intents = intents),
        ModuleInfo(kind = kind),
    ]

_library_rule = rule(impl = _library, attrs = {
    "implementation": attrs.dep(),
    "kind": attrs.enum(IMPLEMENTATIONS),
    "module": attrs.string(),
    "tools": attrs.bool(),
    "plugins": attrs.list(attrs.tuple(attrs.string(), attrs.string(), attrs.string())),
    "sockets": attrs.list(attrs.string()),
    "deps": attrs.list(attrs.dep()),
})

# The body of hb_feature, hb_service and hb_fake.
#
# `sockets` lists the ids of what the module reads. Buck generates a `Sockets` struct with one lazy
# property per socket and `Tools = Toolbox<Sockets>`, and every plugin takes `init(tools:)`.
# Pass `sockets = []` for tools with only the logger and dispatcher. Without `sockets`
# there is no `Tools` and plugins take `init()`.
#
# Each plugin is a Swift type in this module. The generated file has one function per
# socket the module fills, named after the socket, and `plugHandlers` for its intent handlers.
def _module(kind, name, plugins = [], sockets = None, srcs = [], deps = [], exported_deps = [], **kwargs):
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
            visibility = _own_package(),
        )
        srcs.append(":" + name + "_generated")
    _swift_library(name = name + "_swift", srcs = srcs, deps = deps, exported_deps = wired.keys(), visibility = _own_package(), **kwargs)
    _library_rule(
        name = name,
        implementation = ":" + name + "_swift",
        kind = kind,
        visibility = LINKERS,
        module = kwargs["module_name"],
        tools = tools,
        plugins = entries,
        sockets = reads,
        deps = deps + wired.keys(),
    )

# A user-facing area of the app. It can read sockets, fill them and handle intents.
def hb_feature(name, **kwargs):
    _module("feature", name, **kwargs)

# Stateful code with no UI, like storage or networking. It reads and fills sockets.
def hb_service(name, **kwargs):
    _module("service", name, **kwargs)

# A stand-in for a service in tests and preview apps. Only an `hb_app` with `fakes = True` can link it.
def hb_fake(name, **kwargs):
    _module("fake", name, **kwargs)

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
    for p in offered.values():
        if p.kind == "fake" and not ctx.attrs.fakes:
            fail("{} links the fake {}. Only an hb_app with fakes = True can".format(ctx.label.raw_target(), p.library))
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
    "fakes": attrs.bool(),
    "subsystem": attrs.string(),
})

# Checks what the app links and generates its `Assembly` as the `Composition` module. Every single
# socket has exactly one plugin, every intent has exactly one handler and no sockets need each
# other in a cycle. `fakes` lets the app link `hb_fake` modules, for previews and tests.
# `subsystem` is the logger's.
def hb_app(name, deps, fakes = False, subsystem = "dev.example.notes"):
    _assembly_rule(name = name + "_source", deps = deps, fakes = fakes, subsystem = subsystem)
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
