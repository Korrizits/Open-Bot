#!/bin/sh
set -eu

# Only the build host downloads these inputs. Inference never opens a socket.
# Keep large files out of Git. Pin the runtime, simulator sources and weights.
case "${1-}" in
    ""|--simulator) ;;
    *) echo 'Usage: ios/Scripts/prepare-model.sh [--simulator]' >&2; exit 2 ;;
esac
root="$(cd "$(dirname "$0")/../.." && pwd)"
cache="$root/build/ios-model"
mkdir -p "$cache"
stage="$(mktemp -d "$cache/prepare.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
cd "$cache"
digest() { shasum -a 256 "$1" | awk '{ print $1 }'; }
fetch() {
    file="$1"
    if [ -f "$file" ] && [ "$(digest "$file")" = "$2" ]; then return; fi
    echo "Fetching $file for the offline iPhone build"
    curl -fLsS --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 30 \
        --max-time 1800 "$3" -o "$stage/$file"
    [ "$(digest "$stage/$file")" = "$2" ] || { echo "Unexpected SHA-256 for $file." >&2; exit 1; }
    mv "$stage/$file" "$file"
}

fetch qwen.gguf 74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db \
    https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/9217f5db79a29953eb74d5343926648285ec7e67/qwen2.5-0.5b-instruct-q4_k_m.gguf
fetch llama.zip d84b62a546768d49d15a88a2a50ec5e3d899dbb27a8d7c88e6b8f06c43b39c3d \
    https://github.com/ggml-org/llama.cpp/releases/download/b13791/llama-b13791-xcframework.zip

# The pinned upstream release supplies macOS and device binaries only. The
# optional Apple Silicon simulator slice uses the very same source revision.
sim="$cache/sim-b13791/llama.framework"
if [ "${1-}" = "--simulator" ] && [ ! -x "$sim/llama" ]; then
    command -v cmake >/dev/null || { echo "Simulator builds need CMake 3.28 or newer." >&2; exit 1; }
    fetch llama-src.tar.gz d93f8798dcb80f0ad3cf3310c0b931bb7a47a3e517e95868f14bdf1e4bfa89fb \
        https://codeload.github.com/ggml-org/llama.cpp/tar.gz/fb89eb95f8936e56d5ca22241a37f5cb1075dadb
    mkdir -p "$stage/source" "$cache/sim-b13791"
    tar -xzf llama-src.tar.gz --strip-components=1 -C "$stage/source"
    (
        cd "$stage/source"
        # Bound build memory and compile just the Apple Silicon slice.
        sed -e 's/^JOBS_PER_BUILD=.*/JOBS_PER_BUILD=2/' \
            -e 's/arm64;x86_64/arm64/g' -e 's/arm64 x86_64/arm64/g' \
            build-xcframework.sh > simulator.sh
        bash simulator.sh ios-sim
        ditto build-ios-sim/framework/llama.framework "$sim"
    )
fi

# Extract only the two framework directories, never the upstream debug data.
unzip -q llama.zip 'build-apple/llama.xcframework/*/llama.framework/*' -d "$stage"
vendor="$stage/build-apple/llama.xcframework"
set -- -framework "$vendor/ios-arm64/llama.framework" \
    -framework "$vendor/macos-arm64_x86_64/llama.framework"
if [ -x "$sim/llama" ]; then set -- "$@" -framework "$sim"; fi
xcrun xcodebuild -create-xcframework "$@" -output "$stage/llama.xcframework"
mkdir -p "$cache/Runtime"
if [ -d "$cache/Runtime/llama.xcframework" ]; then
    mv "$cache/Runtime/llama.xcframework" "$stage/old.xcframework"
fi
mv "$stage/llama.xcframework" "$cache/Runtime/"
echo 'Verified Qwen 2.5 0.5B Instruct Q4_K_M and llama.cpp b13791.'
