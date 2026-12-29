#!/bin/sh
set -eu

# Check real offline inference with the same model and the macOS slice of
# the pinned runtime. No simulator, signing, login or serving process needed.
root="$(cd "$(dirname "$0")/../.." && pwd)"
"$root/ios/Scripts/prepare-model.sh"
cache="$root/build/ios-model"
frameworks="$cache/Runtime/llama.xcframework/macos-arm64_x86_64"
work="$(mktemp -d "$cache/test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
ln -s "$cache/qwen.gguf" "$work/qwen.gguf"
xcrun swiftc -swift-version 6 -parse-as-library -j 1 -whole-module-optimization \
    -target "$(uname -m)-apple-macos26.0" -F "$frameworks" -framework llama \
    -Xlinker -rpath -Xlinker "$frameworks" \
    "$root"/ios/Core/*.swift "$root/ios/Scripts/OfflineModelCheck.swift" -o "$work/check"
"$work/check" "$@"
