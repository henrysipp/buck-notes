load("//sockets:sockets.bzl", "ALL_SOCKETS")
load(":resolve.bzl", "constant", "resolve")

ToolboxInfo = provider(fields = ["id", "name", "sockets", "props"])
PluginsInfo = provider(fields = ["plugins"])

def _lower(name):
    return name[:1].lower() + name[1:]

def _module(dep):
    return dep.sub_target("swiftmodule")[DefaultInfo].default_outputs[0].basename.removesuffix(".swiftmodule")

def _wire(socket):
    return json.encode({key: getattr(socket, key) for key in ["id", "kind", "name", "prop", "protocol", "module", "many"]})

def _swift_library(name, **kwargs):
    kwargs.setdefault("module_name", name)
    native.apple_library(name = name, preferred_linkage = "static", swift_version = "6", **kwargs)

# Sockets

def _intents(ctx):
    lines = ["import Foundation", ""]
    storage = []
    methods = []
    for name, fields in sorted(ctx.attrs.intents.items()):
        intent = name + "Intent"
        protocol = name + "Handling"
        route = _lower(name)
        params = [key + ": " + typ for key, typ in fields.items()]
        lines.append("public struct " + intent + ": Sendable {")
        lines.extend(["    public let " + param for param in params])
        lines.append("    public init(" + ", ".join(params) + ") {")
        lines.extend(["        self.{0} = {0}".format(key) for key in fields])
        lines.extend(["    }", "}", ""])
        lines.extend(["public protocol " + protocol + ": Sendable {", "    func handle(_ intent: " + intent + ")", "}", ""])
        storage.append("    private var {}: (any {})?".format(route, protocol))
        methods.append("    public func register({0} handler: any {1}) {{ lock.withLock {{ {0} = handler }} }}".format(route, protocol))
        methods.append("    public func send(_ intent: {}) {{ (lock.withLock {{ {} }})!.handle(intent) }}".format(intent, route))

    # Handlers register after construction, so two of them can send to each other.
    lines.extend(["public final class IntentDispatcher: @unchecked Sendable {", "    private let lock = NSLock()"])
    lines.extend(storage + ["    public init() {}"] + methods + ["}"])
    return [DefaultInfo(default_output = ctx.actions.write("Intents.swift", "\n".join(lines) + "\n"))]

_intents_rule = rule(impl = _intents, attrs = {
    "intents": attrs.dict(attrs.string(), attrs.dict(attrs.string(), attrs.string())),
})

def socket_libraries(sockets):
    package = "//" + package_name()
    intents = {}
    for s in sockets:
        if s.package != package:
            fail("{} is not defined in {}".format(s.id, package))
        if s.kind == "intent":
            if s.name in intents:
                fail("two intents named " + s.name)
            intents[s.name] = s.fields
        else:
            _swift_library(name = s.name, srcs = [s.name + ".swift"], exported_deps = s.deps, visibility = ["PUBLIC"])
    _intents_rule(name = "Intents_source", intents = intents)
    _swift_library(name = "Intents", srcs = [":Intents_source"], visibility = ["PUBLIC"])

# Toolboxes

def _toolbox_source(ctx):
    name = ctx.attrs.struct
    fields = ctx.attrs.fields
    lines = ["import " + m for m in ctx.attrs.modules]
    lines.extend(["", "public struct " + name + ": Sendable {"])
    lines.extend(["    public let " + field for field in fields])
    lines.append("    public init(" + ", ".join(fields) + ") {")
    lines.extend(["        self.{0} = {0}".format(field.split(": ")[0]) for field in fields])
    lines.extend(["    }", "}"])
    return [DefaultInfo(default_output = ctx.actions.write(name + ".swift", "\n".join(lines) + "\n"))]

_toolbox_source_rule = rule(impl = _toolbox_source, attrs = {
    "struct": attrs.string(),
    "fields": attrs.list(attrs.string()),
    "modules": attrs.list(attrs.string()),
})

def _toolbox(ctx):
    return ctx.attrs.implementation.providers + [ToolboxInfo(
        id = ctx.label.raw_target(),
        name = ctx.label.name,
        sockets = ctx.attrs.sockets,
        props = ctx.attrs.props,
    )]

_toolbox_rule = rule(impl = _toolbox, attrs = {
    "implementation": attrs.dep(),
    "sockets": attrs.list(attrs.string()),
    "props": attrs.list(attrs.string()),
})

# The struct and its module share the toolbox's name. Every toolbox also carries the dispatcher.
def toolbox(name, sockets = [], package = None, visibility = None):
    package = package or (sockets[0].package if sockets else "//sockets")
    fields = []
    modules = {"Intents": True}
    for s in sockets:
        if s.kind == "intent":
            fail("A toolbox holds sockets. Send {}Intent through tools.dispatcher".format(s.name))
        typ = "any " + s.protocol
        fields.append(s.prop + ": " + ("[" + typ + "]" if s.many else typ))
        modules[s.module] = True
    fields.append("dispatcher: IntentDispatcher")
    _toolbox_source_rule(name = name + "_source", struct = name, fields = fields, modules = sorted(modules.keys()))
    _swift_library(
        name = name + "_swift",
        module_name = name,
        srcs = [":" + name + "_source"],
        exported_deps = [s.library for s in sockets] + [package + ":Intents"],
    )
    _toolbox_rule(
        name = name,
        implementation = ":" + name + "_swift",
        sockets = [s.id for s in sockets],
        props = [s.prop for s in sockets],
        visibility = visibility,
    )

# Libraries

def plugin(socket, name):
    return struct(socket = socket, name = name)

def _collect(deps):
    plugins = {}
    for dep in deps:
        info = dep.get(PluginsInfo)
        if info:
            plugins.update(info.plugins)
    return plugins

def _library(ctx):
    impl = ctx.attrs.implementation
    tools = ctx.attrs.toolbox[ToolboxInfo] if ctx.attrs.toolbox else None
    plugins = _collect(ctx.attrs.deps)
    for wired, symbol in ctx.attrs.plugins:
        socket = json.decode(wired)
        if tools and socket["id"] in tools.sockets:
            fail("{} cannot take a toolbox containing its own socket {}".format(symbol, constant(socket)))
        id = "{} in {}".format(symbol, ctx.label.raw_target())
        plugins[id] = struct(id = id, socket = socket, module = _module(impl), symbol = symbol, toolbox = tools)
    return impl.providers + [PluginsInfo(plugins = plugins)]

_library_rule = rule(impl = _library, attrs = {
    "implementation": attrs.dep(),
    "plugins": attrs.list(attrs.tuple(attrs.string(), attrs.string())),
    "toolbox": attrs.option(attrs.dep(providers = [ToolboxInfo]), default = None),
    "deps": attrs.list(attrs.dep()),
})

# Each plugin is a Swift type in this library. It takes `init(tools:)` when the
# library has a toolbox and `init()` when it doesn't. An app that links the
# library gets its plugins, including those of the hb_apple_library targets it depends on.
def hb_apple_library(name, plugins = [], toolbox = None, deps = [], exported_deps = [], visibility = None, **kwargs):
    wired = {dep: True for dep in exported_deps}
    for p in plugins:
        wired[p.socket.library] = True
    if toolbox:
        wired[toolbox] = True
    kwargs.setdefault("module_name", name)
    _swift_library(name = name + "_swift", deps = deps, exported_deps = wired.keys(), **kwargs)
    _library_rule(
        name = name,
        implementation = ":" + name + "_swift",
        plugins = [(_wire(p.socket), p.name) for p in plugins],
        toolbox = toolbox,
        deps = deps + exported_deps,
        visibility = visibility,
    )

# Apps

def _construct(plugin, built, setup):
    tools = plugin.toolbox
    if not tools:
        return "{}.{}()".format(plugin.module, plugin.symbol)
    name = _lower(tools.name)
    if name not in built:
        built[name] = tools.id
        args = [prop + ": " + prop for prop in tools.props + ["dispatcher"]]
        setup.append("        let {} = {}({})".format(name, tools.name, ", ".join(args)))
    elif built[name] != tools.id:
        fail("conflicting names in assembly: {} and {}".format(built[name], tools.id))
    return "{}.{}(tools: {})".format(plugin.module, plugin.symbol, name)

def _assembly(ctx):
    sockets = [json.decode(s) for s in ctx.attrs.sockets]
    plugins = _collect(ctx.attrs.deps).values()
    ordered, handlers = resolve(sockets, plugins)
    imports = {"Intents": True}
    imports.update({s["module"]: True for s in sockets})
    imports.update({p.module: True for p in plugins})
    imports.update({p.toolbox.name: True for p in plugins if p.toolbox})
    lines = ["import " + m for m in sorted(imports)]
    lines.extend(["", "public final class Assembly {"])
    setup = ["        let dispatcher = IntentDispatcher()"]

    # Each toolbox is built once, right before the first plugin that takes it.
    built = {"dispatcher": "the dispatcher"}
    for s in sockets:
        if built.setdefault(s["prop"], s["id"]) != s["id"]:
            fail("conflicting names in assembly: {} and {}".format(built[s["prop"]], s["id"]))
    for socket, group in ordered:
        prop = socket["prop"]
        typ = "any " + socket["protocol"]
        values = [_construct(p, built, setup) for p in group]
        if socket["many"]:
            typ = "[" + typ + "]"
            value = "[" + ", ".join(values) + "]"
        else:
            value = values[0]
        lines.append("    public let {}: {}".format(prop, typ))
        setup.append("        let {}: {} = {}".format(prop, typ, value))
        setup.append("        self.{0} = {0}".format(prop))
    for socket, p in handlers:
        value = _construct(p, built, setup)
        setup.append("        dispatcher.register({}: {})".format(socket["prop"], value))
    lines.extend(["    public let dispatcher: IntentDispatcher", "    public init() {"])
    lines.extend(setup + ["        self.dispatcher = dispatcher", "    }", "}"])
    return [DefaultInfo(default_output = ctx.actions.write("Assembly.swift", "\n".join(lines) + "\n"))]

_assembly_rule = rule(impl = _assembly, attrs = {
    "deps": attrs.list(attrs.dep()),
    "sockets": attrs.list(attrs.string()),
})

# The libraries an app links decide what fills each socket.
def app_graph(name, deps, sockets = ALL_SOCKETS):
    packages = {s.package: True for s in sockets}
    if len(packages) != 1:
        fail("An app's sockets come from one package: " + ", ".join(packages.keys()))
    protocols = [s.library for s in sockets if s.kind == "socket"]
    _assembly_rule(name = name + "_source", deps = deps, sockets = [_wire(s) for s in sockets])
    _swift_library(
        name = name,
        module_name = "Composition",
        srcs = [":" + name + "_source"],
        exported_deps = deps + protocols + [packages.keys()[0] + ":Intents"],
    )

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
