#!/bin/bash
# Bootstrap outside the main cell so the prelude can load before this project's
# toolchains exist. Only the ignored copy of the pinned prelude is edited.
set -euo pipefail
cd .build
mkdir -p apple
python3 - <<'PY'
import pathlib
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory(dir=".") as tmp:
    root = pathlib.Path(tmp)
    (root / ".buckroot").touch()
    (root / ".buckconfig").write_text("[cells]\n  root = .\n  prelude = prelude\n[external_cells]\n  prelude = bundled\n")
    subprocess.run(["../buck2", "expand-external-cell", "prelude"], cwd=root, check=True)
    subprocess.run(["../buck2", "kill"], cwd=root, check=True)

    # OSS sets the optional ad-hoc signer to None. Buck 2026-12-01 still
    # dereferences it when analyzing even a static apple_library.
    patches = [
        ("apple_tools.bzl", "ctx.attrs.adhoc_codesign_tool[RunInfo]",
         "ctx.attrs.adhoc_codesign_tool[RunInfo] if ctx.attrs.adhoc_codesign_tool else None"),
        ("apple_toolchain_types.bzl", '"adhoc_codesign_tool": provider_field(RunInfo)',
         '"adhoc_codesign_tool": provider_field(RunInfo | None)'),
    ]
    for filename, old, new in patches:
        path = root / "prelude" / "apple" / filename
        text = path.read_text()
        if text.count(old) != 1:
            raise SystemExit("Recheck optional signing support in " + filename)
        path.write_text(text.replace(old, new))
    shutil.copytree(root / "prelude", "apple/prelude", dirs_exist_ok=True)
PY
version=$(xcodebuild -version | awk '/^Xcode /{print $2}')
sim=$(xcrun --sdk iphonesimulator --show-sdk-path)
device=$(xcrun --sdk iphoneos --show-sdk-path)
mac=$(xcrun --sdk macosx --show-sdk-path)
cat >apple/xcode.conf <<CONFIG
[notes]
  xcode_version = $version
  iphonesimulator = $sim
  iphoneos = $device
  macosx = $mac
CONFIG
touch apple/ready
