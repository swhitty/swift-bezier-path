# Contributing to BezierPath

## Building and testing

The package needs Swift 6.4. The tests run on macOS, because they compare against CoreGraphics and BezierKit:

```bash
swift test
```

The library itself also has to keep building for WebAssembly and Embedded Swift: the README's [WebAssembly](README.md#webassembly-wasi) section has the commands.

## Visual tests

The tests are written with Swift Testing, and most of them draw what they test as SVG:

```bash
swift test
open TestOutput/index.html
```

`TestOutput/` is ignored by git. Each test writes `TestOutput/<area>/<name>.svg`, and `index.html` is a gallery of every SVG in the folder, grouped by area. Each SVG is also attached to its test, so it shows up in Xcode's test report.

Each drawing shows the path's structure: filled dots mark where each subpath starts, arrows show each segment's direction, and grey squares are control points joined to their curve by handles. The exact path data is kept in the SVG's `<desc>`, ready to paste into a new fixture.

- **Fixtures** (`Tests/Support/PathFixture.swift`): named paths grouped by what they exercise: basic shapes, open paths, special cubics (loops, cusps, degenerate cubics), multiple contours, self-intersections and degenerate cases. There are also `PathPair`s for operations between two paths. Tests take the catalog as arguments, for example `@Test(arguments: PathFixture.drawable)`.
- **Path data** (`Tests/Support/SVGPathParser.swift`): tests write paths as SVG path data, `let path: BezierPath = "M 10 10 L 90 90 Z"`. Only absolute `M`, `L`, `C` and `Z` are supported; anything else throws.
- **Drawing** (`Tests/Support/SVGDocument.swift`): add paths, rects, lines and labelled points, then `SVGOutput.write(svg, to: "area/name")`.

Known bugs are recorded with `withKnownIssue`, so they show up in the results without failing the run.
