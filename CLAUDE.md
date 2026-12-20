# BezierPath

Swift 6.4 package (`swift-tools-version: 6.4`, Swift 6 language mode, warnings are errors). README.md covers usage and the WASI setup; CONTRIBUTING.md covers the visual tests.

Benchmarks and comparisons with other libraries live in the private sibling repository `../swift-bezier-path-benchmark`, not here. It compiles this package's `Sources` as its own target, so its benchmarks use `package` API (`curves`, `intersections(with:)`): renaming or removing `package` API can break them.

## Build and test

```bash
swift test                                   # macOS, default Xcode toolchain
```

## README

The README's Usage examples and their images (`Images/example-*.svg`) come from `Artwork/Examples.swift` in `../swift-bezier-path-benchmark`, which runs the same code line for line: change the two together, and redraw the images with `swift run BezierPathArtwork` there. Copy only the `example-*.svg` files back unless asked to redraw the streamlines too.

## Source files

Every Swift file except `Package.swift` starts with the zlib header that `Sources/Point.swift` has, as in SwiftDraw and swift-woff2: the file name, `swift-bezier-path`, "Created by Simon Whitty on D/M/YY." and "Copyright YYYY Simon Whitty" with the day the file was created, the repository URL and the full zlib notice. A file's description goes below the header in its own comment.

## WASI / Embedded Swift

The `BezierPath` library target must keep building for WASI, both full and Embedded. After changing anything in `Sources/`, check both:

```bash
swiftly run swift build +6.4.4 --swift-sdk swift-6.4.4-RELEASE_wasm --target BezierPath
swiftly run swift build +6.4.4 --swift-sdk swift-6.4.4-RELEASE_wasm-embedded --target BezierPath
```

Also check that it still compiles for bare-metal Embedded Swift (no OS, no C library module). This build needs the deprecated native build system, because SwiftPM's default one links with the macOS linker:

```bash
swiftly run swift build +6.4.4 -c release --build-system native --triple armv7em-none-none-eabi -Xswiftc -enable-experimental-feature -Xswiftc Embedded --target BezierPath --scratch-path .build/embedded
```

- Use `+6.4.4` per command. Don't run `swiftly use`: the default toolchain stays Xcode.
- A Wasm SDK only works with the swift.org toolchain of exactly the same version. To move to a newer release, install the toolchain and its SDK together (README.md has the commands), then update the version here and in the README.
- Build only `--target BezierPath`. The tests rely on CoreGraphics, BezierKit and file APIs that WASI lacks, so they don't build for Wasm.

### Browser demo

`Demo/` is a browser demo of the Wasm build (README.md has details). `Demo/build.sh` writes `Demo/Web/BezierPath.wasm`. The `wasm-demo` entry in `.claude/launch.json` serves `Demo/Web` on 127.0.0.1:8123 for the Browser pane.

- `Demo/Wasm/Exports.swift` (target `BezierPathWasm`) is the JavaScript-facing API. It lives in this package so it can call `package` API such as `intersections(with:)`. Its command codes (0 move, 1 line, 2 curve, 3 close) must match `encode()` in `Demo/Web/index.html`.
- After changing `Sources/` or the exports, run `Demo/build.sh` and reload the page to check that bounds and crossings still draw.

Rules for `Sources/` that keep these builds working:

- No `import Foundation`: Embedded Swift has none. For math functions, import the platform C library the way `Polynomial.swift` does (`#if canImport(Darwin)` … `WASILibc` …). A new libm function also needs an `@_extern(c)` declaration in `LibmShim.swift`, for bare metal.
- Apple frameworks (SwiftUI, CoreGraphics) stay behind `#if canImport`.
- No dynamic casts or existentials of marker protocols such as `BitwiseCopyable`.
