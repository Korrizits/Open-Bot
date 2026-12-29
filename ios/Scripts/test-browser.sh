#!/bin/sh
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/build"
work="$(mktemp -d "$root/build/web-check.XXXXXX")"
trap 'rm -f "$work/check"; rmdir "$work"' EXIT
trap 'exit 1' HUP INT TERM
ios="$root/ios"
xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library -j 1 -whole-module-optimization \
    -target "$(uname -m)-apple-macos26.0" \
    "$ios/Core/TextRules.swift" "$ios/Core/WebTable.swift" \
    "$ios/OpenBot/WebPageContents.swift" "$ios/OpenBot/WebPageMoves.swift" \
    "$ios/OpenBot/WebDraftScript.swift" "$ios/Scripts/BrowserCheck.swift" -o "$work/check"
"$work/check"
