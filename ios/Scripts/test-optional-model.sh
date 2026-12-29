#!/bin/sh
# Opt in to a real 1.12 GB download using the exact in-app transport.
# Everything stays inside a fresh test directory and is removed on exit.
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
cache="$root/build/ios-model"
frameworks="$cache/Runtime/llama.xcframework/macos-arm64_x86_64"
[ -d "$frameworks" ] || "$root/ios/Scripts/prepare-model.sh"
work="$(mktemp -d "$cache/optional.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
xcrun swiftc -swift-version 6 -parse-as-library -j 1 -whole-module-optimization \
    -target "$(uname -m)-apple-macos26.0" -F "$frameworks" -framework llama \
    -Xlinker -rpath -Xlinker "$frameworks" \
    "$root"/ios/Core/*.swift "$root/ios/Scripts/OptionalModelCheck.swift" -o "$work/check"
"$work/check"
