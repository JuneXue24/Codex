#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
arch="$(uname -m)"
xcrun clang -target "$arch-apple-macos14.0" -c Sources/Bridge.c -o "$temp/bridge.o"
xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" -parse-as-library \
    -module-cache-path "${IDEABOX_MODULE_CACHE:-$temp/cache}" -import-objc-header Sources/Bridge.h \
    Sources/Domain.swift Sources/Database.swift Sources/Exchange.swift \
    Tests/Regression.swift "$temp/bridge.o" -lcmark-gfm -larchive -o "$temp/regression"
"$temp/regression"

