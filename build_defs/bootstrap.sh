#!/bin/bash
set -euo pipefail
mkdir -p .build
cd .build
[[ $(uname -sm) == "Darwin arm64" ]] || { echo 'Requires Apple Silicon macOS'; exit 1; }
archive=meta/buck2/releases/download/2026-12-01/buck2-aarch64-apple-darwin.zst
curl -fLsS --retry 2 "https://github.com/$archive" -o buck2.zst
echo "4bc5ccbb9bb5362391b5009735e6afb30f59b3b22407ddaf5819b566d678f937  buck2.zst" | shasum -a 256 -c -
zstd -df buck2.zst -o buck2.tmp
chmod +x buck2.tmp
mv buck2.tmp buck2
