#!/bin/sh
#
# Builds the BezierPathWasm target with Embedded Swift and copies the module
# next to the demo page as Demo/Web/BezierPath.wasm.
#
# Needs the Swift 6.4.4 toolchain and its Wasm SDK (see README.md). Then:
#
#   Demo/build.sh
#   python3 -m http.server 8000 --directory Demo/Web
#
set -eu
cd "$(dirname "$0")/.."

VERSION=6.4.4
SDK="swift-$VERSION-RELEASE_wasm-embedded"

build() {
    # A reactor module has no main: the page calls _initialize, then the exports.
    swiftly run swift build "+$VERSION" \
        --swift-sdk "$SDK" \
        -c release \
        --product BezierPathWasm \
        --scratch-path .build/wasm \
        -Xswiftc -Xclang-linker -Xswiftc -mexec-model=reactor \
        -Xswiftc -Osize \
        -Xlinker --strip-all \
        "$@"
}

build
cp "$(build --show-bin-path)/BezierPathWasm.wasm" Demo/Web/BezierPath.wasm

# Binaryen's wasm-opt (brew install binaryen) shrinks the module by about
# 16%, or 6% under brotli, with the same results and speed. Stripping drops
# the target-features section, so the features Swift emits are named here.
if command -v wasm-opt > /dev/null; then
    wasm-opt Demo/Web/BezierPath.wasm -Os --converge \
        --enable-bulk-memory --enable-sign-ext --enable-mutable-globals \
        --enable-nontrapping-float-to-int \
        -o Demo/Web/BezierPath.wasm
else
    echo "wasm-opt not found: skipping it (brew install binaryen)"
fi
echo "Wrote Demo/Web/BezierPath.wasm ($(wc -c < Demo/Web/BezierPath.wasm | tr -d ' ') bytes)"
