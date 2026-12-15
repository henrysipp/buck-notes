load("@prelude//apple:apple_toolchain_types.bzl", "AppleToolchainInfo")
load("@prelude//apple/swift:swift_toolchain_types.bzl", "SwiftObjectFormat", "SwiftToolchainInfo")
load("@prelude//apple/validation:required_reasons_tools.bzl", "RequiredReasonsToolsInfo")
load("@prelude//cxx:cxx_toolchain_types.bzl", "CxxPlatformInfo", "CxxToolchainInfo", "ObjcCompilerInfo", "ObjcxxCompilerInfo", "LinkerInfo")

def _tool(name):
    return RunInfo(args = ["/usr/bin/xcrun", name])

def _impl(ctx):
    sdk = ctx.attrs.sdk
    platform = ctx.attrs.platform
    cxx = ctx.attrs.cxx[CxxToolchainInfo]
    fields = {k: getattr(cxx, k) for k in dir(cxx)}
    fields["objc_compiler_info"] = ObjcCompilerInfo(**{k: getattr(cxx.c_compiler_info, k) for k in dir(cxx.c_compiler_info)})
    fields["objcxx_compiler_info"] = ObjcxxCompilerInfo(**{k: getattr(cxx.cxx_compiler_info, k) for k in dir(cxx.cxx_compiler_info)})
    fields["minimum_os_version"] = "14.0" if sdk == "macosx" else "18.0"
    linker = {k: getattr(cxx.linker_info, k) for k in dir(cxx.linker_info)}
    linker["linker_flags"] = cxx.linker_info.linker_flags + ["-isysroot", ctx.attrs.path]
    fields["linker_info"] = LinkerInfo(**linker)
    # The simulator POC does not ship privacy-report or index-merge tools.
    unavailable = RunInfo(args = ["/usr/bin/false"])
    return [
        DefaultInfo(),
        AppleToolchainInfo(
            architecture = "arm64",
            sdk_name = sdk,
            sdk_path = ctx.attrs.path,
            platform_path = platform,
            xcode_version = ctx.attrs.version,
            cxx_platform_info = CxxPlatformInfo(name = sdk + "-arm64", deps_aliases = [sdk]),
            cxx_toolchain_info = CxxToolchainInfo(**fields),
            compile_resources_locally = True,
            extra_linker_outputs = [],
            installer = ctx.label,
            installer_tool = _tool("simctl"),
            merge_index_store = unavailable,
            required_reasons_tools = RequiredReasonsToolsInfo(analyzer = unavailable, validator = unavailable),
            **{name: _tool(name) for name in ["actool", "codesign", "codesign_allocate", "copy_scene_kit_assets", "dsymutil", "ibtool", "libtool", "lipo", "momc", "xctest"]}
        ),
        SwiftToolchainInfo(
            architecture = "arm64",
            compiler = cmd_args(ctx.attrs.wrapper[RunInfo], "/usr/bin/xcrun", "--sdk", sdk, "swiftc"),
            compiler_flags = [],
            mk_swift_comp_db = ctx.attrs.compdb[RunInfo],
            mk_swift_interface = cmd_args(ctx.attrs.wrapper[RunInfo], ctx.attrs.interface[RunInfo]),
            object_format = SwiftObjectFormat("object"),
            platform_path = platform,
            resource_dir = None,
            sdk_debug_info = None,
            sdk_module_path_prefixes = {},
            sdk_path = ctx.attrs.path,
            supports_relative_resource_dir = False,
            swift_experimental_features = {"5": [], "6": []},
            swift_upcoming_features = {"5": [], "6": []},
            swift_stdlib_tool = _tool("swift-stdlib-tool"),
            swift_stdlib_tool_flags = [],
            uncompiled_clang_sdk_modules_deps = {},
            uncompiled_swift_sdk_modules_deps = {},
        ),
    ]

local_apple = rule(impl = _impl, is_toolchain_rule = True, attrs = {
    "sdk": attrs.string(),
    "path": attrs.string(),
    "platform": attrs.string(),
    "version": attrs.string(),
    "cxx": attrs.toolchain_dep(default = "toolchains//:cxx"),
    "wrapper": attrs.exec_dep(default = "prelude//apple/tools:swift_exec"),
    "interface": attrs.exec_dep(default = "prelude//apple/tools:make_swift_interface"),
    "compdb": attrs.exec_dep(default = "prelude//apple/tools:make_swift_comp_db"),
})
