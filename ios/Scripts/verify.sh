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
share="$app/PlugIns/OpenBotShare.appex"
test "$(readkey "$app" NSSupportsLiveActivities)" = true || fail "Live Activities disabled."
test "$(readkey "$app" CFBundleURLTypes.0.CFBundleURLSchemes.0)" = openbot-live || fail "Missing activity link."
test "$(readkey "$app" UIBackgroundModes.0)" = audio || fail "Missing dictation audio mode."
test "$(readkey "$app" CFBundleDocumentTypes.0.CFBundleTypeRole)" = Viewer || fail "Missing document handoff."
test "$(readkey "$app" LSSupportsOpeningDocumentsInPlace)" = true || fail "Document access disabled."
test -f "$app/PrivacyInfo.xcprivacy" || fail "Missing privacy manifest."
plutil -lint "$app/PrivacyInfo.xcprivacy"
test "$(plutil -extract NSPrivacyTracking raw -o - "$app/PrivacyInfo.xcprivacy")" = false || fail "Unexpected tracking declaration."
test "$(readkey "$widget" NSExtension.NSExtensionPointIdentifier)" = com.apple.widgetkit-extension || fail "Missing widget."
test "$(readkey "$widget" CFBundleIdentifier)" = "$(readkey "$app" CFBundleIdentifier).activity" || fail "Wrong extension ID."
test "$(readkey "$widget" CFBundleVersion)" = "$(readkey "$app" CFBundleVersion)" || fail "Wrong extension build."
test "$(readkey "$widget" CFBundleShortVersionString)" = "$(readkey "$app" CFBundleShortVersionString)" || fail "Wrong extension version."
test "$(readkey "$share" NSExtension.NSExtensionPointIdentifier)" = com.apple.share-services || fail "Missing Share extension."
test "$(readkey "$share" NSExtension.NSExtensionPrincipalClass)" = OpenBotShare.ShareViewController || fail "Wrong share controller."
test "$(readkey "$share" CFBundleIdentifier)" = "$(readkey "$app" CFBundleIdentifier).share" || fail "Wrong share ID."
test "$(readkey "$share" CFBundleVersion)" = "$(readkey "$app" CFBundleVersion)" || fail "Wrong share build."
test "$(readkey "$share" CFBundleShortVersionString)" = "$(readkey "$app" CFBundleShortVersionString)" || fail "Wrong share version."
test "$(readkey "$share" OpenBotShareGroup)" = "$(readkey "$app" OpenBotShareGroup)" || fail "Mismatched share groups."
test "$(readkey "$app" UTExportedTypeDeclarations.0.UTTypeIdentifier)" = com.korrizits.openbot.share-package || fail "Missing share type."
if LC_ALL=C grep -aEq 'chatgpt.tokens.use.direct|CLIProxyAPI/v8/sdk/translator|llama_model_load_from_file' "$share/OpenBotShare"; then
    fail "Unexpected provider or runtime in the Share extension."
fi
test -s "$app/Assets.car" || fail "Missing application icon catalog."
test -s "$app/ModelLicenses.txt" || fail "Missing model and runtime notices."
cmp "$(dirname "$0")/../OpenBot/ModelLicenses.txt" "$app/ModelLicenses.txt" || fail "Unexpected notices."
grep -q 'github.com/router-for-me/CLIProxyAPI/v8 v8.1.40' "$app/ProxyLicenses.txt" || fail "Missing CLIProxyAPI notices."
grep -aq 'chatgpt.tokens.use.direct' "$app/OpenBot" || fail "Missing on-device sign-in."
grep -aq 'github.com/router-for-me/CLIProxyAPI/v8/sdk/translator' "$app/OpenBot" || fail "Missing linked CLIProxyAPI."
xcrun otool -L "$app/OpenBot" | grep -q HomeKit.framework || fail "Apple Home controls missing."
test ! -e "$app/Frameworks/OpenBotProxy.framework" || fail "Unexpected proxy framework."
grep -aq 'https://huggingface.co/oauth/' "$app/OpenBot" || fail "Missing direct Hugging Face sign-in."
grep -aq 'https://openrouter.ai/api/v1/auth/keys' "$app/OpenBot" || fail "Missing direct OpenRouter connection."
for permission in NSCalendarsFullAccessUsageDescription NSRemindersFullAccessUsageDescription NSContactsUsageDescription NSLocationWhenInUseUsageDescription NSAlarmKitUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription NSCameraUsageDescription NSLocalNetworkUsageDescription NSHomeKitUsageDescription NSFaceIDUsageDescription; do
    test -n "$(readkey "$app" "$permission")" || fail "Missing usage description for $permission."
done
if strings "$app/OpenBot" | grep -Eq -- '--mail-files|--file-handoff|--model-file-source|--share-queue|--share-link|--share-send|--share-system|--test-shared-browser|--test-keychain|--test-article-cards|Birch Loop|--test-home|Pine House|com.korrizits.openbot.sharetesthost|--test-phone-store|--offline-research|--bot-messages|--routine-check|--meeting-check|--mail-check|--test-web-stores|--test-web-result-forms|--test-page-moves|--test-page-sample|Cedar trail guide|--test-handoff|--test-island|--busy-bot|--chat-preview|--reply-cards|--offline-check|--apple-check|--photo-review|--ui-test|openbot-ui-check|Demo appointment'; then
    fail "Simulator workspace included in device build."
fi
model="$app/qwen.gguf"
runtime="$app/Frameworks/llama.framework/llama"
test -f "$model" && test ! -L "$model" || fail "Missing offline weights."
test "$(shasum -a 256 "$model" | awk '{print $1}')" = 74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db || fail "Unexpected Qwen model."
test -x "$runtime" && test ! -L "$runtime" || fail "Missing offline inference runtime."
test "$(shasum -a 256 "$runtime" | awk '{print $1}')" = cf91a07a14757b144e2fd50ffe4fa9f4f824dfb08542e81cd37d99d12fe95b4d || fail "Unexpected llama.cpp binary."
xcrun otool -L "$app/OpenBot" | grep -q '@rpath/llama.framework/llama ' || fail "Offline runtime not linked."
test "$(find "$app" -iname '*.gguf' | wc -l)" -eq 1 || fail "Unexpected additional model file."
echo "Verified bundled Qwen weights, licenses and native inference runtime."
for target in "$app" "$widget" "$share"; do
    plutil -lint "$target/Info.plist"
    executable="$target/$(readkey "$target" CFBundleExecutable)"
    test -x "$executable" || fail "Missing executable."
    test "$(readkey "$target" DTPlatformName)" = iphoneos || fail "Expected device platform."
    test "$(xcrun lipo -archs "$executable")" = arm64 || fail "Expected arm64."
    xcrun vtool -show-build "$executable" | grep -Eq 'platform[[:space:]]+IOS$' || fail "Expected device binary."
    if LC_ALL=C grep -aEq '/Users/[^/]+/|/var/folders/|DerivedData/Build/Intermediates' "$executable"; then
        fail "Local build path in distribution executable."
    fi
    if strings "$executable" | grep -Eq -- '--ui-test|--test-island|--test-handoff|--chat-preview|--reply-cards|--offline-check|--qwen-check|--apple-check|TestModel'; then
        fail "Simulator fixture in distribution build."
    fi
done
echo "Verified unsigned device IPA and embedded Live Activity and Share extensions."
