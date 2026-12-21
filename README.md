[![Build](https://github.com/swhitty/swift-bezier-path/actions/workflows/build.yml/badge.svg)](https://github.com/swhitty/swift-bezier-path/actions/workflows/build.yml)
[![Codecov](https://codecov.io/gh/swhitty/swift-bezier-path/graphs/badge.svg)](https://codecov.io/gh/swhitty/swift-bezier-path)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fswhitty%2Fswift-bezier-path%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/swhitty/swift-bezier-path)
[![Swift 6.4](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fswhitty%2Fswift-bezier-path%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/swhitty/swift-bezier-path)

# BezierPath

Fast, full-featured Bézier paths in pure Swift: boolean operations that keep curves, strokes, offsets, dashes, intersections, curve fitting and more. Boolean operations run 2–4× faster than CoreGraphics. It needs no Foundation, so it runs everywhere from Apple platforms to WebAssembly and Embedded Swift, and [in your browser](https://whileloop.com/swift-bezier-path).

![Streamlines: a domed roofline and the curves beneath it, drawn by BezierPath](Images/streamlines-animated.svg)

## Installation

BezierPath needs Swift 6.4, and macOS, iOS or tvOS 27 on Apple platforms. Add it to your package's dependencies:

```swift
dependencies: [
    .package(url: "https://github.com/swhitty/swift-bezier-path.git", from: "0.1.0")
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "BezierPath", package: "swift-bezier-path")
    ])
]
```

## Usage

### Shapes

A path is built from moves, lines, curves and closes, or from shapes: rounded rects, ellipses, circles and arcs.

```swift
import BezierPath

var square = BezierPath()
square.roundedRect(Rect(min: Point(x: 20, y: 20), max: Point(x: 140, y: 140)), radius: 20, style: .continuous)

var circle = BezierPath()
circle.circle(center: Point(x: 140, y: 140), radius: 60)
```

![A rounded square and a circle overlapping its bottom-right corner](Images/example-shapes.svg)

Rounded rects have `.circular` corners by default, the same segments CoreGraphics draws. `.continuous` corners are the smoother ones of SwiftUI and iOS icons, and match SwiftUI's `RoundedRectangle` and `UnevenRoundedRectangle`.

`BezierPath` is noncopyable, so it never pays for copy-on-write checks: call `copy()` when you need a second one.

### Adding

Each boolean operation returns a new path and leaves both of its operands as they were. In the images, the dashed lines are the shapes it started from.

`union` is the area either path covers, as one outline:

```swift
let added = square.union(circle)
```

![The square and the circle joined into one filled shape](Images/example-union.svg)

### Subtracting

`subtracting` cuts one path out of another:

```swift
let cut = square.subtracting(circle)
```

![The square with the circle cut out of its corner](Images/example-subtracting.svg)

### Intersecting

`intersection` keeps only the area both paths cover:

```swift
let overlap = square.intersection(circle)
```

![Only the quarter where the square and the circle overlap](Images/example-intersection.svg)

`symmetricDifference` keeps the area either covers, but not both:

```swift
let either = square.symmetricDifference(circle)
```

![The square and the circle with their overlap left empty](Images/example-symmetric-difference.svg)

Every operation takes a `fillRule:` for how each path's own overlaps fill: `.nonZero` by default, `.evenOdd`, or `.positive` and `.negative`, which count only loops winding one way.

### Dividing

`Pathfinder` works on a stack of shapes, the last on top, as Illustrator's Pathfinder does. `divide` splits them into every separate piece their outlines make:

```swift
var shapes = UniqueArray<BezierPath>(capacity: 2)
shapes.append(square.copy())
shapes.append(circle.copy())

let pieces = Pathfinder.divide(shapes)
// 3 pieces: the square's part, the circle's part and the overlap.
// pieces[i].path is a piece's outline, pieces[i].shape the topmost shape covering it.
```

![The square and the circle divided into three pieces: the square's part, the overlap and the circle's part](Images/example-divide.svg)

`Pathfinder` also has `trim`, `merge`, `crop` and `outline`.

### Drawing

On Apple platforms, paths convert to and from `CGPath`, so SwiftUI can draw them:

```swift
import SwiftUI

let cgPath = added.cgPath       // BezierPath to CGPath
let path = BezierPath(cgPath)   // and back

let shape = Path(cgPath).fill(.teal)
```

The other CoreGraphics types convert both ways too:

| BezierPath | CoreGraphics |
|---|---|
| `BezierPath(cgPath)` | `path.cgPath` |
| `Point(cgPoint)` | `point.cgPoint` |
| `Rect(cgRect)` | `rect.cgRect` |
| `AffineTransform(cgAffineTransform)` | `transform.cgAffineTransform` |
| `BezierPath.FillRule(cgPathFillRule)` | `CGPathFillRule(fillRule)`, nil for `.positive` and `.negative` |
| `BezierPath.LineCap(cgLineCap)` | `CGLineCap(lineCap)` |
| `BezierPath.LineJoin(cgLineJoin)` | `CGLineJoin(lineJoin)` |

The images above are drawn by the library itself, with the code shown.

## WebAssembly (WASI)

The `BezierPath` library builds for WASI, including Embedded Swift. Each Swift SDK for Wasm only works with the swift.org toolchain of the same version, so install both with [swiftly](https://www.swift.org/install/macos/):

```bash
swiftly install 6.4.4
swiftly run swift sdk install https://download.swift.org/swift-6.4.4-release/wasm-sdk/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE_wasm.artifactbundle.tar.gz --checksum 01e9c7af493f398d545050d5279901fff0fd9f3d0bd2fb345fd5ea862063a734 +6.4.4
```

That installs two SDKs, `swift-6.4.4-RELEASE_wasm` and `swift-6.4.4-RELEASE_wasm-embedded`. Build the library target with either:

```bash
swiftly run swift build +6.4.4 --swift-sdk swift-6.4.4-RELEASE_wasm --target BezierPath
swiftly run swift build +6.4.4 --swift-sdk swift-6.4.4-RELEASE_wasm-embedded --target BezierPath
```

Only the library target builds for Wasm: the tests rely on CoreGraphics, BezierKit and file APIs that WASI lacks. The library imports no Foundation. Math functions come from the platform C library (see `Sources/Polynomial.swift`), and the CoreGraphics extensions are behind `#if canImport(CoreGraphics)`.

### Browser demo

**[Try it live](https://whileloop.com/swift-bezier-path)**

`Demo/` runs the library in a web page. Drag a path's points and a line: on every move, the Swift module computes the path's bounds and where it crosses the line, and the page draws the results.

```bash
Demo/build.sh
python3 -m http.server 8123 --directory Demo/Web
open http://localhost:8123
```

- `Demo/Wasm/Exports.swift` is the `BezierPathWasm` target: C functions exported to JavaScript (`bp_alloc`, `bp_bounds`, `bp_intersections`) that pass paths as a flat list of numbers in Wasm memory. On other platforms it builds as a stub executable.
- `Demo/build.sh` builds it with the Embedded SDK as a reactor module (`_initialize`, no `main`), optimised for size, stripped and, if Binaryen's `wasm-opt` is installed (`brew install binaryen`), shrunk further, to about 290 KB, or 100 KB served with brotli. Its only import is WASI's `random_get`, which the page supplies with `crypto.getRandomValues`, so no WASI runtime is needed.
- `Demo/Web/index.html` is the whole page, with no dependencies. The built `BezierPath.wasm` beside it is git-ignored.

## Contributing

The tests draw what they check as SVG, in a gallery you can open after `swift test`. [CONTRIBUTING.md](CONTRIBUTING.md) explains how they work.
