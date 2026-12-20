//
//  Exports.swift
//  swift-bezier-path
//
//  Created by Simon Whitty on 19/12/26.
//  Copyright 2026 Simon Whitty
//
//  Distributed under the permissive zlib license
//  Get the latest version from here:
//
//  https://github.com/swhitty/swift-bezier-path
//
//  This software is provided 'as-is', without any express or implied
//  warranty.  In no event will the authors be held liable for any damages
//  arising from the use of this software.
//
//  Permission is granted to anyone to use this software for any purpose,
//  including commercial applications, and to alter it and redistribute it
//  freely, subject to the following restrictions:
//
//  1. The origin of this software must not be misrepresented; you must not
//  claim that you wrote the original software. If you use this software
//  in a product, an acknowledgment in the product documentation would be
//  appreciated but is not required.
//
//  2. Altered source versions must be plainly marked as such, and must not be
//  misrepresented as being the original software.
//
//  3. This notice may not be removed or altered from any source distribution.
//

// C-style functions the browser demo calls through WebAssembly exports.
//
// Paths cross the boundary as a flat list of Doubles in Wasm memory, one
// command after another:
//
//   0 x y                   move
//   1 x y                   line
//   2 c1x c1y c2x c2y x y   curve
//   3                       close
//   4 cx cy x y             quadratic curve (results only)
//   5                       end of one piece (results only)
//
// JavaScript allocates the buffers with `bp_alloc` and reads results back
// from the same memory. Build with Demo/build.sh.

#if arch(wasm32)

import BezierPath

@_expose(wasm, "bp_alloc")
@_cdecl("bp_alloc")
func alloc(_ count: Int) -> UnsafeMutablePointer<Double> {
    UnsafeMutablePointer<Double>.allocate(capacity: count)
}

@_expose(wasm, "bp_free")
@_cdecl("bp_free")
func free(_ pointer: UnsafeMutablePointer<Double>) {
    unsafe pointer.deallocate()
}

/// Writes the path's bounds to `out` as minX, minY, maxX, maxY.
@_expose(wasm, "bp_bounds")
@_cdecl("bp_bounds")
func bounds(_ data: UnsafePointer<Double>, _ count: Int, _ out: UnsafeMutablePointer<Double>) {
    let path = unsafe makePath(data, count)
    let rect = path.bounds
    unsafe out[0] = rect.min.x
    unsafe out[1] = rect.min.y
    unsafe out[2] = rect.max.x
    unsafe out[3] = rect.max.y
}

/// Writes up to `capacity` crossings with the line to `out` as x, y pairs
/// and returns how many there are in total.
@_expose(wasm, "bp_intersections")
@_cdecl("bp_intersections")
func intersections(
    _ data: UnsafePointer<Double>, _ count: Int,
    _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double,
    _ out: UnsafeMutablePointer<Double>, _ capacity: Int
) -> Int {
    let path = unsafe makePath(data, count)
    let points = path.intersections(with: (Point(x: x0, y: y0), Point(x: x1, y: y1)))
    for i in 0..<min(points.count, capacity) {
        unsafe out[i * 2] = points[i].x
        unsafe out[i * 2 + 1] = points[i].y
    }
    return points.count
}

/// The operations `bp_operate` runs; the codes match `operations` in
/// Demo/Web/index.html.
private enum Operation: Int {
    case union, intersection, subtracting, symmetricDifference
    case knife, offset, stroke, brush, dash, roundCorners, warp, trim, samples
}

/// Runs operation `op` on the path, with `other` as the second shape where
/// the operation takes one, and up to two parameters. Writes the result to
/// `out` in the command format when it fits in `capacity` Doubles, and
/// returns how many it needs either way (-1 for an unknown operation).
@_expose(wasm, "bp_operate")
@_cdecl("bp_operate")
func operate(
    _ op: Int,
    _ data: UnsafePointer<Double>, _ count: Int,
    _ otherData: UnsafePointer<Double>, _ otherCount: Int,
    _ p0: Double, _ p1: Double,
    _ out: UnsafeMutablePointer<Double>, _ capacity: Int
) -> Int {
    guard let operation = Operation(rawValue: op) else { return -1 }
    let path = unsafe makePath(data, count)
    let other = unsafe makePath(otherData, otherCount)
    var writer = unsafe Writer(out: out, capacity: capacity)
    switch operation {
    case .union: writer.write(path.union(other))
    case .intersection: writer.write(path.intersection(other))
    case .subtracting: writer.write(path.subtracting(other))
    case .symmetricDifference: writer.write(path.symmetricDifference(other))
    case .knife:
        let pieces = path.knifed(by: other)
        for i in 0..<pieces.count {
            writer.write(pieces[i])
            writer.append(5)
        }
    case .offset: writer.write(path.offset(by: p0, accuracy: 0.05))
    case .stroke: writer.write(path.stroked(width: p0, lineCap: .round, lineJoin: .round, accuracy: 0.05))
    case .brush: writer.write(path.stroked(widths: .tapered(start: 0, middle: p0, end: 0), accuracy: 0.05))
    case .dash: writer.write(path.dashed(pattern: [p0, p1]))
    case .roundCorners: writer.write(path.roundedCorners(radius: p0))
    case .warp:
        let styles = WarpStyle.allCases
        let style = styles[min(max(Int(p1), 0), styles.count - 1)]
        writer.write(path.warped(style, bend: p0, tolerance: 0.05))
    case .trim: writer.write(path.trimmed(from: p0, to: p1))
    case .samples:
        // Evenly spaced points, each as a move to it.
        for sample in PathMeasure(path).samples(count: Int(p0)) {
            writer.append(0, sample.point.x, sample.point.y)
        }
    }
    return writer.count
}

/// Appends commands to the output, counting past its end.
@safe private struct Writer {
    let out: UnsafeMutablePointer<Double>
    let capacity: Int
    var count = 0

    mutating func append(_ values: Double...) {
        for value in values {
            if count < capacity { unsafe out[count] = value }
            count += 1
        }
    }

    mutating func write(_ path: borrowing BezierPath) {
        let segments = path.segments
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p): append(0, p.x, p.y)
            case let .line(to: p): append(1, p.x, p.y)
            case let .quadCurve(to: p, control: c): append(4, c.x, c.y, p.x, p.y)
            case let .curve(to: p, control1: c1, control2: c2): append(2, c1.x, c1.y, c2.x, c2.y, p.x, p.y)
            case .close: append(3)
            }
        }
    }
}

/// Reads the flat command list. Stops at the first unknown or truncated command.
private func makePath(_ data: UnsafePointer<Double>, _ count: Int) -> BezierPath {
    var path = BezierPath()
    var i = 0
    func point(_ offset: Int) -> Point {
        unsafe Point(x: data[i + offset], y: data[i + offset + 1])
    }
    while i < count {
        switch unsafe data[i] {
        case 0 where i + 3 <= count:
            path.move(to: point(1))
            i += 3
        case 1 where i + 3 <= count:
            path.line(to: point(1))
            i += 3
        case 2 where i + 7 <= count:
            path.curve(to: point(5), control1: point(1), control2: point(3))
            i += 7
        case 3:
            path.close()
            i += 1
        default:
            return path
        }
    }
    return path
}

#else

@main
struct BezierPathWasm {
    static func main() {
        print("BezierPathWasm only does something in WebAssembly. Run Demo/build.sh.")
    }
}

#endif
