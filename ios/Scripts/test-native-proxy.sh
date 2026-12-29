#!/bin/sh
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
[ "$(uname -m)" = arm64 ] || { echo "Run native checks on Apple silicon." >&2; exit 2; }
"$root/ios/Scripts/prepare-proxy.sh"
lib="$root/build/gpt/Runtime/OpenBotProxy.xcframework/macos-arm64"
work="$(mktemp -d "$root/build/gpt/test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
xcrun swiftc -swift-version 6 -parse-as-library -j 1 -whole-module-optimization \
    -target arm64-apple-macos26.0 -I "$lib/Headers" "$lib/libOpenBotProxy.a" \
    "$root"/ios/Core/*.swift "$root/ios/Scripts/NativeProxyCheck.swift" -o "$work/check"
"$work/check"
