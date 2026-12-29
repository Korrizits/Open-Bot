#!/bin/sh
# Prepare an offline, statically linked CLIProxyAPI translator and sign-in helper.
# Only the app target links it. No proxy daemon or private data is bundled.
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
cache="$root/build/gpt"
runtime="$cache/Runtime"
mkdir -p "$runtime" "$cache/tmp"
stage="$(mktemp -d "$cache/slices.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' INT HUP TERM
case "$(uname -m)" in
    arm64) arch=arm64; digest=8b4ad658d0e26c675a8ea1577dd19720e0abaa71d1b74745fb780e271889674d ;;
    x86_64) arch=amd64; digest=2fe7122cfcb50fd1e41e804402900c9ff142bd00aa9e4ffaa0de4f0340b0b5e6 ;;
    *) echo "Build Open Bot on macOS with Xcode installed." >&2; exit 2 ;;
esac
version=1.26.12
export GOROOT="$cache/go" GOPATH="$cache/gopath" GOCACHE="$cache/cache" GOTMPDIR="$cache/tmp"
export GOTOOLCHAIN=local GOENV=off GOWORK=off GOMAXPROCS=2 GOFLAGS='-p=2' GOTELEMETRY=off
export PATH="$GOROOT/bin:$PATH"
if [ ! -x "$GOROOT/bin/go" ]; then
    curl --fail --location --proto '=https' --retry 3 \
      "https://go.dev/dl/go$version.darwin-$arch.tar.gz" -o "$stage/go.tar.gz"
    echo "$digest  $stage/go.tar.gz" | shasum -a 256 -c -
    tar -xzf "$stage/go.tar.gz" -C "$stage" go
    mv "$stage/go" "$GOROOT"
fi
[ "$(go env GOVERSION)" = "go$version" ] || { echo "Expected Go $version under $GOROOT" >&2; exit 1; }
cd "$root/ios/Proxy"
go test -mod=readonly ./...
build_slice() (
    sdk="$1"
    target="$2"
    os="$3"
    mkdir -p "$stage/$sdk"
    export CC="$(xcrun --sdk "$sdk" --find clang)" CGO_ENABLED=1 GOOS="$os" GOARCH=arm64
    export CGO_CFLAGS="-isysroot $(xcrun --sdk "$sdk" --show-sdk-path) -target $target"
    export CGO_LDFLAGS="$CGO_CFLAGS"
    go build -mod=readonly -buildvcs=false -buildmode=c-archive -trimpath -ldflags='-s -w' \
        -o "$stage/$sdk/libOpenBotProxy.a" .
    go list -mod=readonly -deps -f '{{if .Module}}{{if not .Module.Main}}{{.Module.Path}} {{.Module.Version}} {{.Module.Dir}}{{end}}{{end}}' . \
        > "$stage/$sdk/modules.txt"
)
build_slice iphoneos arm64-apple-ios26.0 ios
build_slice iphonesimulator arm64-apple-ios26.0-simulator ios
build_slice macosx arm64-apple-macos26.0 darwin
{
    echo "Open Bot · On-device CLIProxyAPI"
    echo "Go $version"
    cat "$GOROOT/LICENSE"
    cat "$stage"/*/modules.txt | LC_ALL=C sort -u | while read -r path tag dir; do
        [ -n "$path" ] || continue
        printf '\n\n%s %s\n\n' "$path" "$tag"
        found=false
        for item in LICENSE LICENSE.txt COPYING NOTICE NOTICE.txt; do
            if [ -f "$dir/$item" ]; then
                cat "$dir/$item"
                printf '\n'
                found=true
            fi
        done
        "$found" || { echo "Missing notices for $path" >&2; exit 1; }
    done
} > "$stage/ProxyLicenses.txt"
xcodebuild -create-xcframework \
    -library "$stage/iphoneos/libOpenBotProxy.a" -headers "$PWD/Headers" \
    -library "$stage/iphonesimulator/libOpenBotProxy.a" -headers "$PWD/Headers" \
    -library "$stage/macosx/libOpenBotProxy.a" -headers "$PWD/Headers" \
    -output "$stage/OpenBotProxy.xcframework"
if [ -d "$runtime/OpenBotProxy.xcframework" ]; then
    mv "$runtime/OpenBotProxy.xcframework" "$stage/previous"
fi
mv "$stage/OpenBotProxy.xcframework" "$runtime/"
mv "$stage/ProxyLicenses.txt" "$runtime/"
echo "Prepared native CLIProxyAPI for iPhone and Apple silicon."
