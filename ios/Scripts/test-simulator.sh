#!/bin/sh
# Run on a new isolated Simulator. No permission changes on existing devices.
set -eu
usage() {
    cat <<'HELP'
Usage: ios/Scripts/test-simulator.sh [--live-web] [--system-tools] [--prepared] [--only=Suite/testName ...]
  --live-web      Test on public sites and a public model catalog, without keys.
  --system-tools  Exercise sharing, Calendar, Reminders and AlarmKit on the temporary phone.
  --prepared      Reuse dependencies from prepare-model.sh --simulator and prepare-proxy.sh.
  --only=...      Select a test class or a test within it. Repeat for several.
                  Example: --only=OpenBotUITests/testPrivateConversation
HELP
}
export TEST_RUNNER_OPENBOT_LIVE_WEB=0 TEST_RUNNER_OPENBOT_ALARM=0 TEST_RUNNER_OPENBOT_CALENDAR=0 TEST_RUNNER_OPENBOT_SYSTEM_SHARE=0
prepared=0
filters=""
for option in "$@"; do
    case "$option" in
        --live-web) export TEST_RUNNER_OPENBOT_LIVE_WEB=1 ;;
        --system-tools) export TEST_RUNNER_OPENBOT_ALARM=1 TEST_RUNNER_OPENBOT_CALENDAR=1 TEST_RUNNER_OPENBOT_SYSTEM_SHARE=1 ;;
        --prepared) prepared=1 ;;
        --only=*)
            name=${option#--only=}
            case "$name" in
                ""|*[!A-Za-z0-9_/]*|/*|*/|*/*/*) usage >&2; exit 2 ;;
            esac
            case "$name" in
                OpenBotUITests|DelegationUITests|ShareSystemUITests) ;;
                OpenBotUITests/test*|DelegationUITests/test*|ShareSystemUITests/test*) ;;
                *) usage >&2; exit 2 ;;
            esac
            filters="$filters -only-testing:OpenBotUITests/$name" ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

[ "$(uname -m)" = arm64 ] || { echo 'Use an Apple silicon Mac with the iOS 26 SDK.' >&2; exit 2; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
if [ "$prepared" = 0 ]; then
    ios/Scripts/prepare-model.sh --simulator
    ios/Scripts/prepare-proxy.sh
fi
[ -s build/ios-model/qwen.gguf ] && [ -d build/ios-model/Runtime/llama.xcframework ] &&
    [ -d build/gpt/Runtime/OpenBotProxy.xcframework ] || {
    echo 'Missing native dependencies. Rerun without --prepared.' >&2
    exit 2
}
out="$root/build/ios-work"
derived="$out/DerivedData"
mkdir -p "$out"
run="$(mktemp -d "$out/ui-tests.XXXXXX")"
echo "Results will be in $run/OpenBot.xcresult"
build() {
    xcodebuild -project ios/OpenBot.xcodeproj -scheme OpenBot -configuration Debug \
        -jobs 2 -derivedDataPath "$derived" "$@"
}
build -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    COMPILER_INDEX_STORE_ENABLE=NO build-for-testing
# Reuse this exact build. Avoid keeping another project build service and
# indexing the simulator SDK while WebKit and the local model are running.
testplan="$derived/Build/Products/OpenBot_iphonesimulator$(xcrun --sdk iphonesimulator --show-sdk-version)-arm64.xctestrun"
[ -f "$testplan" ] || { echo 'Xcode did not produce the expected simulator test plan.' >&2; exit 1; }
app="$derived/Build/Products/Debug-iphonesimulator/OpenBot.app"
identifier="$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")"
[ -n "$identifier" ]

name="Open Bot Tests $(basename "$run")"
device="$(xcrun simctl create "$name" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro)"
printf '%s\n' "$device" | grep -Eq '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$' || exit 1
cleanup() {
    if xcrun simctl list devices | grep -Fq "$name ($device)"; then
        xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
        xcrun simctl delete "$device" || echo "Could not remove temporary simulator $name." >&2
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
if [ "$TEST_RUNNER_OPENBOT_SYSTEM_SHARE" = 1 ]; then
    ios/Scripts/ShareHost/build.sh "$run/host"
    xcrun simctl install "$device" "$run/host/ShareHost.app"
fi
if [ "$TEST_RUNNER_OPENBOT_CALENDAR" = 1 ]; then
    for service in calendar reminders; do
        xcrun simctl privacy "$device" grant "$service" "$identifier"
    done
fi
# Filters contain only the validated identifiers above.
set -f
# shellcheck disable=SC2086
set -- $filters
xcodebuild -xctestrun "$testplan" -jobs 1 -destination "platform=iOS Simulator,id=$device" \
    -resultBundlePath "$run/OpenBot.xcresult" -parallel-testing-enabled NO \
    -testLanguage en -testRegion US "$@" test-without-building
