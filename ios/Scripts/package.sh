#!/bin/sh
set -eu

# Build only the iPhone target. The Simulator binary is not installable on
# a phone even when both builds happen to use the arm64 CPU architecture.
root="$(cd "$(dirname "$0")/../.." && pwd)"
"$root/ios/Scripts/prepare-model.sh"
"$root/ios/Scripts/prepare-proxy.sh"
out="$root/build/ios-work"
derived="$out/DerivedData"
mkdir -p "$out/release"
staging="$(mktemp -d "$out/export.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
trap 'exit 1' HUP INT TERM

xcodebuild \
  -project "$root/ios/OpenBot.xcodeproj" -scheme OpenBot \
  -configuration Release -destination "generic/platform=iOS" \
  -derivedDataPath "$derived" -jobs 2 CODE_SIGNING_ALLOWED=NO build

product="$derived/Build/Products/Release-iphoneos/OpenBot.app"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$product/Info.plist")"
name="OpenBot-$version-iPhone-unsigned.ipa"
mkdir -p "$staging/Payload"
ditto --norsrc "$product" "$staging/Payload/OpenBot.app"
# A Release build can retain linker debug maps with absolute paths to the
# builder's object files. Strip only the staged Mach-O files. Keep the
# original build products and their matching dSYMs for local diagnostics.
staged="$staging/Payload/OpenBot.app"
for target in "$staged" "$staged/PlugIns/OpenBotActivity.appex" "$staged/PlugIns/OpenBotShare.appex"; do
    executable="$(plutil -extract CFBundleExecutable raw -o - "$target/Info.plist")"
    xcrun strip -S "$target/$executable"
done
ditto -c -k --norsrc --keepParent "$staging/Payload" "$staging/$name"
"$root/ios/Scripts/verify.sh" "$staging/$name"
mv -f "$staging/$name" "$out/release/$name"
printf '\nBuilt %s\n' "$out/release/$name"
printf 'Unsigned IPA. Sign the app, its framework and both extensions before installing.\n'
