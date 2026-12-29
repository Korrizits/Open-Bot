#!/bin/sh
set -eu

# This script checks the unsigned package produced by package.sh.
if [ "$#" -ne 1 ]; then
    echo "Usage: ios/Scripts/verify.sh path/to/OpenBot.ipa" >&2
    exit 2
fi
archive="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
fail() { echo "IPA verification failed. $1" >&2; exit 1; }
readkey() { plutil -extract "$2" raw -o - "$1/Info.plist"; }

unzip -tq "$archive"
if unzip -Z1 "$archive" | grep -Ev '^Payload/($|OpenBot\.app/)' | grep -q .; then
    fail "Unexpected files outside the application."
fi
if unzip -Z1 "$archive" | grep -Eiq '(^|/)(\.\.|_CodeSignature|__MACOSX|\.DS_Store|workspace\.json|\.env|__preview\.dylib)|\.(mobileprovision|xcuserstate|pem|pfx|p12|sqlite|log|swift|debug\.dylib)$'; then
    fail "Unexpected signature, debug data, credential, or local file."
fi
ditto -x -k "$archive" "$work"
app="$work/Payload/OpenBot.app"
widget="$app/PlugIns/OpenBotActivity.appex"
test "$(readkey "$app" NSSupportsLiveActivities)" = true || fail "Live Activities disabled."
test "$(readkey "$app" CFBundleURLTypes.0.CFBundleURLSchemes.0)" = openbot-live || fail "Missing activity link."
test "$(readkey "$app" UIBackgroundModes.0)" = audio || fail "Missing dictation audio mode."
test -f "$app/PrivacyInfo.xcprivacy" || fail "Missing privacy manifest."
plutil -lint "$app/PrivacyInfo.xcprivacy"
test "$(plutil -extract NSPrivacyTracking raw -o - "$app/PrivacyInfo.xcprivacy")" = false || fail "Unexpected tracking declaration."
test "$(readkey "$widget" NSExtension.NSExtensionPointIdentifier)" = com.apple.widgetkit-extension || fail "Missing widget."
test "$(readkey "$widget" CFBundleIdentifier)" = "$(readkey "$app" CFBundleIdentifier).activity" || fail "Wrong extension ID."
test "$(readkey "$widget" CFBundleVersion)" = "$(readkey "$app" CFBundleVersion)" || fail "Wrong extension build."
test "$(readkey "$widget" CFBundleShortVersionString)" = "$(readkey "$app" CFBundleShortVersionString)" || fail "Wrong extension version."
test -s "$app/Assets.car" || fail "Missing application icon catalog."
for target in "$app" "$widget"; do
    plutil -lint "$target/Info.plist"
    executable="$target/$(readkey "$target" CFBundleExecutable)"
    test -x "$executable" || fail "Missing executable."
    test "$(readkey "$target" DTPlatformName)" = iphoneos || fail "Expected device platform."
    test "$(xcrun lipo -archs "$executable")" = arm64 || fail "Expected arm64."
    xcrun vtool -show-build "$executable" | grep -Eq 'platform[[:space:]]+IOS$' || fail "Expected device binary."
    if strings "$executable" | grep -Eq -- '--ui-test|--test-island|--chat-preview|--reply-cards|--offline-check|TestModel'; then
        fail "Simulator fixture in distribution build."
    fi
done
echo "Verified unsigned device IPA and embedded Live Activity extension."
