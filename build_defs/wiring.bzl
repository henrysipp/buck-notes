load(":resolve.bzl", "resolve")

SwiftProtocol = provider(fields = ["name", "module"])
SocketInfo = provider(fields = ["contract", "multiple"])

def _module(dep):
    return dep.sub_target("swiftmodule")[DefaultInfo].default_outputs[0].basename.removesuffix(".swiftmodule")

def _protocol(ctx):
    lib = ctx.attrs.implementation
    return lib.providers + [SwiftProtocol(name = ctx.label.name, module = _module(lib))]

_protocol_rule = rule(impl = _protocol, attrs = {"implementation": attrs.dep()})

def swift_protocol(name, src, deps = []):
    # Compile once, even when several sockets expose the same protocol.
    native.apple_library(
        name = name + "_swift",
        module_name = name + "Socket",
        srcs = [src],
        exported_deps = deps,
        preferred_linkage = "static",
        swift_version = "6",
    )
    _protocol_rule(name = name, implementation = ":" + name + "_swift", visibility = ["PUBLIC"])
    return ":" + name

def _socket(ctx):
    contract = ctx.attrs.contract[SwiftProtocol]
    # Forward the native module, replacing the protocol marker with a socket.
    apple = [p for p in ctx.attrs.contract.providers if p != contract]
    return apple + [SocketInfo(contract = contract, multiple = ctx.attrs.multiple)]

_socket_rule = rule(impl = _socket, attrs = {
    "contract": attrs.dep(providers = [SwiftProtocol]),
    "multiple": attrs.bool(default = False),
})

def socket(name, contract, multiple = False):
    _socket_rule(name = name, contract = contract, multiple = multiple, visibility = ["PUBLIC"])

ToolboxInfo = provider(fields = ["id", "name", "sockets"])

def _toolbox_source(ctx):
    if not ctx.attrs.sockets:
        fail("A toolbox needs at least one socket")
    fields = {}
    modules = {}
    for dep in ctx.attrs.sockets:
        socket = dep[SocketInfo]
        if dep.label.name in fields:
            fail("conflicting socket names in toolbox: " + dep.label.name)
        typ = "any " + socket.contract.name
        fields[dep.label.name] = "[" + typ + "]" if socket.multiple else typ
        modules[socket.contract.module] = True
    name = ctx.attrs.struct
    lines = ["import " + m for m in sorted(modules.keys())]
    lines.extend(["", "public struct " + name + " {"])
    lines.extend(["    public let {}: {}".format(key, typ) for key, typ in fields.items()])
    lines.append("    public init(" + ", ".join([key + ": " + typ for key, typ in fields.items()]) + ") {")
    lines.extend(["        self.{} = {}".format(key, key) for key in fields])
    lines.extend(["    }", "}"])
    return [DefaultInfo(default_output = ctx.actions.write(name + ".swift", "\n".join(lines) + "\n"))]

_toolbox_source_rule = rule(impl = _toolbox_source, attrs = {
    "struct": attrs.string(),
    "sockets": attrs.list(attrs.dep(providers = [SocketInfo])),
})

def _toolbox(ctx):
    sockets = [d.label.raw_target() for d in ctx.attrs.sockets]
    return ctx.attrs.implementation.providers + [ToolboxInfo(id = ctx.label.raw_target(), name = ctx.label.name, sockets = sockets)]

_toolbox_rule = rule(impl = _toolbox, attrs = {
    "implementation": attrs.dep(),
    "sockets": attrs.list(attrs.dep(providers = [SocketInfo])),
})

def toolbox(name, sockets, visibility = None):
    # The struct and its module share the toolbox's name.
    _toolbox_source_rule(name = name + "_source", struct = name, sockets = sockets)
    native.apple_library(
        name = name + "_swift",
        module_name = name,
        srcs = [":" + name + "_source"],
        exported_deps = sockets,
        preferred_linkage = "static",
        swift_version = "6",
    )
    _toolbox_rule(name = name, implementation = ":" + name + "_swift", sockets = sockets, visibility = visibility)

Intent = provider(fields = ["id", "name", "fields"])
Catalog = provider(fields = ["intents"])
Binding = provider(fields = ["id", "kind", "target", "module", "symbol", "inputs", "socket", "toolbox"])

def _lower(name):
    return name[:1].lower() + name[1:]

def _intent(ctx):
    return [DefaultInfo(), Intent(id = ctx.label.raw_target(), name = ctx.label.name, fields = ctx.attrs.fields)]

_intent_rule = rule(impl = _intent, attrs = {"fields": attrs.dict(attrs.string(), attrs.string())})

def intent(name, fields = {}):
    _intent_rule(name = name, fields = fields, visibility = ["PUBLIC"])

def _catalog(ctx):
    intents = sorted([d[Intent] for d in ctx.attrs.intents], key = lambda i: str(i.id))
    lines = []
    params = []
    assignments = []
    methods = []
    routes = {}
    for i in intents:
        name = i.name + "Intent"
        route = _lower(i.name)
        if route in routes:
            fail("Conflicting intent names: {} and {}".format(routes[route], i.id))
        routes[route] = i.id
        fields = [key + ": " + typ for key, typ in i.fields.items()]
        lines.append("public struct " + name + ": Sendable {")
        lines.extend(["    public let " + field for field in fields])
        lines.append("    public init(" + ", ".join(fields) + ") {")
        lines.extend(["        self." + key + " = " + key for key in i.fields])
        lines.extend(["    }", "}", ""])
        signature = "(" + name + ", IntentDispatcher) -> Void"
        params.append(route + ": @escaping " + signature)
        assignments.append("        self." + route + " = " + route)
        methods.append("    private let " + route + ": " + signature)
        methods.append("    public func send(_ intent: " + name + ") { " + route + "(intent, self) }")
    lines.append("public final class IntentDispatcher {")
    lines.extend(methods)
    lines.append("    public init(" + ", ".join(params) + ") {")
    lines.extend(assignments + ["    }", "}"])
    src = ctx.actions.write("Intents.swift", "\n".join(lines) + "\n")
    return [DefaultInfo(default_output = src), Catalog(intents = intents)]

_catalog_rule = rule(impl = _catalog, attrs = {"intents": attrs.list(attrs.dep(providers = [Intent]))})

def intent_catalog():
    # Recursive queries are CLI-only. Make discovers these labels before analysis.
    intents = read_root_config("intent_catalog", package_name().replace("/", "_"), "").split()
    _catalog_rule(name = "catalog", intents = intents, visibility = ["PUBLIC"])
    native.apple_library(name = "all", module_name = "Intents", srcs = [":catalog"],
                         preferred_linkage = "static", swift_version = "6", visibility = ["PUBLIC"])

def _binding(ctx):
    impl = ctx.attrs.implementation
    target = ctx.attrs.target.label.raw_target()
    socket = ctx.attrs.target.get(SocketInfo)
    available = [d.label.raw_target() for d in ctx.attrs.sockets]
    tools = ctx.attrs.toolbox[ToolboxInfo] if ctx.attrs.toolbox else None
    inputs = tools.sockets if tools else []
    if ctx.attrs.kind == "provider":
        if not socket:
            fail("Expected a socket: " + str(target))
        if target not in available:
            fail("Provider must depend on its socket: " + str(target))
        if target in inputs:
            fail("Provider cannot take its own socket from a toolbox: " + str(target))
    elif not ctx.attrs.target.get(Intent):
        fail("Expected an intent: " + str(target))
    # Link only selected implementations through the composition library.
    return impl.providers + [Binding(
        id = ctx.label.raw_target(),
        kind = ctx.attrs.kind,
        target = target,
        module = _module(impl),
        symbol = ctx.attrs.symbol,
        inputs = inputs,
        socket = socket,
        toolbox = tools,
    )]

_registration = rule(impl = _binding, attrs = {
    "kind": attrs.enum(["handler", "provider"]),
    "target": attrs.dep(),
    "symbol": attrs.string(),
    "variants": attrs.option(attrs.list(attrs.string()), default = None),
    "implementation": attrs.dep(),
    "toolbox": attrs.option(attrs.dep(providers = [ToolboxInfo]), default = None),
    "sockets": attrs.query(),
})

def _register(name, kind, target, implementation, symbol, toolbox, variants):
    if variants != None and (not variants or not all(variants)):
        fail("Specify at least one variant or omit variants to register everywhere")
    _registration(
        name = name or symbol,
        kind = kind,
        target = target,
        implementation = implementation,
        symbol = symbol,
        toolbox = toolbox,
        variants = variants,
        sockets = "kind('^_socket_rule$', deps({}, 1))".format(implementation),
        visibility = ["root//apps:", "root//tests:"],
    )

# A registration with a toolbox receives it as `tools:`. Without one it takes no sockets.
def handles_intent(intent, implementation, handler, toolbox = None, name = None, variants = None):
    _register(name, "handler", intent, implementation, handler, toolbox, variants)

def provides_socket(socket, implementation, provider, toolbox = None, name = None, variants = None):
    _register(name, "provider", socket, implementation, provider, toolbox, variants)

def _arguments(binding, built, setup):
    tools = binding.toolbox
    if not tools:
        return []
    name = _lower(tools.name)
    if name not in built:
        built[name] = tools.id
        sockets = [s.name + ": " + s.name for s in tools.sockets]
        setup.append("        let {} = {}({})".format(name, tools.name, ", ".join(sockets)))
    elif built[name] != tools.id:
        fail("conflicting names in assembly: {} and {}".format(built[name], tools.id))
    return ["tools: " + name]

def _assembly(ctx):
    intents = ctx.attrs.catalog[Catalog].intents
    bindings = [d[Binding] for d in ctx.attrs.registrations]
    providers, handlers = resolve(intents, bindings)
    imports = {b.module: True for b in bindings}
    imports.update({group[0].socket.contract.module: True for group in providers})
    imports.update({b.toolbox.name: True for b in bindings if b.toolbox})
    lines = ["import Intents"] + ["import " + m for m in sorted(imports)]
    lines.extend(["", "public final class Assembly {", "    public let dispatcher: IntentDispatcher"])
    setup = []
    # Each toolbox is built once, right before the first registration that takes it.
    built = {group[0].target.name: group[0].target for group in providers}
    for group in providers:
        socket = group[0].socket
        prop = group[0].target.name
        typ = "any " + socket.contract.name
        constructors = [b.module + "." + b.symbol + "(" + ", ".join(_arguments(b, built, setup)) + ")" for b in group]
        if socket.multiple:
            typ = "[" + typ + "]"
            value = "[" + ", ".join(constructors) + "]"
        else:
            value = constructors[0]
        lines.append("    public let " + prop + ": " + typ)
        setup.append("        let " + prop + ": " + typ + " = " + value)
        setup.append("        self." + prop + " = " + prop)
    routes = []
    for i in intents:
        b = handlers[i.id]
        args = ["intent", "dispatcher: dispatcher"] + _arguments(b, built, setup)
        routes.append("            " + _lower(i.name) + ": { intent, dispatcher in " + b.module + "." + b.symbol + ".handle(" + ", ".join(args) + ") }")
    lines.append("    public init() {")
    lines.extend(setup)
    lines.extend(["        dispatcher = IntentDispatcher(", ",\n".join(routes), "        )", "    }", "}"])
    return [DefaultInfo(default_output = ctx.actions.write("Assembly.swift", "\n".join(lines) + "\n"))]

_assembly_rule = rule(impl = _assembly, attrs = {
    "catalog": attrs.dep(providers = [Catalog]),
    "registrations": attrs.list(attrs.dep(providers = [Binding])),
})

def app_graph(name, catalog = "//features", registrations = None):
    # Filter before creating dependencies so inactive providers never enter
    # the app's compilation or link graph. Negative tests use explicit fixtures.
    if registrations == None:
        key = catalog.removeprefix("//").replace("/", "_")
        discovered = json.decode(read_root_config("registration_catalog", key, "{}"))
        registrations = [label for label, variants in discovered.items() if variants == None or name in variants]
    _assembly_rule(name = name + "_source", catalog = catalog + ":catalog", registrations = registrations)
    native.apple_library(name = name, module_name = "Composition", srcs = [":" + name + "_source"],
                         exported_deps = registrations + [catalog + ":all"],
                         preferred_linkage = "static", swift_version = "6")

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
