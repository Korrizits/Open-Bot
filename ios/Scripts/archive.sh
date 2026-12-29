#!/bin/sh
set -eu

# Use a local team and existing signing assets. Never request new certificates,
# register devices, upload to a store, or mix personal files into public builds.
usage() {
    printf '%s\n' \
        'Usage: ios/Scripts/archive.sh TEAM_ID BUNDLE_ID [ExportOptions.plist]' \
        'Archive locally using existing Xcode signing materials.' \
        'With an export options plist, also export a signed IPA locally.'
}
if [ "$#" -eq 1 ] && [ "$1" = "--help" ]; then usage; exit 0; fi
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then usage >&2; exit 2; fi

team="$1"
bundle="$2"
if ! printf '%s' "$team" | grep -Eq '^[A-Z0-9]{10}$' || [ "$(printf '%s' "$team" | wc -c)" -ne 10 ]; then
    echo "Enter your ten-character Apple Team ID." >&2
    exit 2
fi
case "$bundle" in
    *[!A-Za-z0-9.-]*|.*|*.|*..*|-*) echo "Invalid app bundle identifier." >&2; exit 2 ;;
esac
if ! printf '%s' "$bundle" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9][A-Za-z0-9-]*)+$'; then
    echo "Use a reverse-DNS bundle identifier." >&2
    exit 2
fi

if [ "$#" -eq 3 ]; then
    options="$3"
    case "$options" in /*) ;; *) options="$PWD/$options" ;; esac
    plutil -lint "$options" >/dev/null || { echo "Invalid export options." >&2; exit 2; }
    destination="$(plutil -extract destination raw -o - "$options" 2>/dev/null || echo export)"
    [ "$destination" = export ] || { echo "Only local exports are supported." >&2; exit 2; }
fi

root="$(cd "$(dirname "$0")/../.." && pwd)"
"$root/ios/Scripts/prepare-model.sh"
"$root/ios/Scripts/prepare-proxy.sh"
parent="$root/build/ios-work/personal"
umask 077
mkdir -p "$parent"
work="$(mktemp -d "$parent/Archive.XXXXXX")"
archive="$work/OpenBot.xcarchive"
xcodebuild -project "$root/ios/OpenBot.xcodeproj" -scheme OpenBot \
    -configuration Release -destination "generic/platform=iOS" \
    -derivedDataPath "$parent/DerivedData" -archivePath "$archive" -jobs 2 \
    "DEVELOPMENT_TEAM=$team" "OPENBOT_BUNDLE_ID=$bundle" archive

app="$archive/Products/Applications/OpenBot.app"
widget="$app/PlugIns/OpenBotActivity.appex"
share="$app/PlugIns/OpenBotShare.appex"
codesign --verify --strict "$app/Frameworks/llama.framework"
codesign --verify --strict "$widget"
codesign --verify --strict "$share"
codesign --verify --strict "$app"
[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")" = "$bundle" ]
[ "$(plutil -extract CFBundleIdentifier raw -o - "$widget/Info.plist")" = "$bundle.activity" ]
[ "$(plutil -extract CFBundleIdentifier raw -o - "$share/Info.plist")" = "$bundle.share" ]
printf 'Local signed archive at %s\n' "$archive"
if [ "$#" -eq 3 ]; then
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$work/export" \
        -exportOptionsPlist "$options"
    set -- "$work/export"/*.ipa
    [ "$#" -eq 1 ] && [ -f "$1" ] || { echo "Expected one signed IPA." >&2; exit 1; }
    unzip -tq "$1"
    printf 'Personal signed export at %s\n' "$1"
fi
