#!/bin/sh
# Build only for an arm64 iPhone simulator. The caller supplies a new output folder.
set -eu
source_dir="$(cd "$(dirname "$0")" && pwd)"
destination="${1:?Supply an empty build directory}"
test ! -e "$destination/ShareHost.app"
mkdir -p "$destination/ShareHost.app"
cp "$source_dir/Info.plist" "$destination/ShareHost.app/"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -swift-version 6 -parse-as-library -sdk "$sdk" \
    -target arm64-apple-ios26.0-simulator -module-cache-path "$destination/Modules" \
    -o "$destination/ShareHost.app/ShareHost" "$source_dir/ShareHost.swift"
codesign -s - --force "$destination/ShareHost.app"
