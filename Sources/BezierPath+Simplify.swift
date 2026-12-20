//
//  BezierPath+Simplify.swift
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

//  Point reduction, as Clipper2's RamerDouglasPeucker and SimplifyPaths, for
//  paths that may hold curves: curves flat to within the tolerance become
//  lines, zero-length segments go, and each run of lines keeps only the
//  vertices Ramer–Douglas–Peucker needs. Curves that aren't flat stay as
//  they are and anchor the runs between them.
//
//  Distances are to segments, not infinite lines, so every point of the
//  result lies within the tolerance of the original and every point of the
//  original within the tolerance of the result.

public extension SegmentContainer where Self: ~Copyable {

    /// The same shape with fewer points, within `tolerance` of the original.
    func simplified(tolerance: Double) -> BezierPath {
        var result = BezierPath(capacity: segments.count)
        var items: [BezierCurve] = []
        var points: [Point] = []
        var keep: [Bool] = []
        var stack: [(Int, Int)] = []
        RectClip.forEachSubpath(self, closing: false) { curves, closed in
            items.removeAll(keepingCapacity: true)
            for curve in curves {
                items.append(Simplify.isFlat(curve, tolerance) ? BezierCurve(from: curve.from, to: curve.to) : curve)
            }
            let hasCurve = items.contains { $0.order != .line }
            // A closed subpath starts after a curve, so no run of lines
            // wraps round its start; one of only lines starts at a corner
            // Ramer–Douglas–Peucker keeps: the vertex farthest from its start.
            if closed {
                if hasCurve {
                    let first = items.firstIndex { $0.order != .line }! + 1
                    if first < items.count { items = Array(items[first...] + items[..<first]) }
                } else {
                    var far = 0
                    var best = -1.0
                    for k in items.indices {
                        let d = items[k].from.distance(to: items[0].from)
                        if d > best {
                            best = d
                            far = k
                        }
                    }
                    if far > 0 { items = Array(items[far...] + items[..<far]) }
                }
            }

            let start = items[0].from
            result.move(to: start)
            var pen = start
            var k = 0
            while k < items.count {
                if items[k].order != .line {
                    result.append(items[k].segment)
                    pen = items[k].to
                    k += 1
                    continue
                }
                // A run of lines: its vertices, simplified.
                points.removeAll(keepingCapacity: true)
                points.append(items[k].from)
                while k < items.count && items[k].order == .line {
                    points.append(items[k].to)
                    k += 1
                }
                if closed && !hasCurve {
                    // Both halves of the polygon, split at the start vertex
                    // and the one farthest from it.
                    var far = 0
                    var best = -1.0
                    for i in points.indices where points[i].distance(to: points[0]) > best {
                        best = points[i].distance(to: points[0])
                        far = i
                    }
                    Simplify.reduce(points, tolerance, keep: &keep, stack: &stack, split: far)
                } else {
                    Simplify.reduce(points, tolerance, keep: &keep, stack: &stack, split: nil)
                }
                for i in 1..<points.count where keep[i] && points[i] != pen {
                    // Z draws the last line back to the start.
                    if closed && k == items.count && i == points.count - 1 && points[i] == start { break }
                    result.line(to: points[i])
                    pen = points[i]
                }
            }
            if closed { result.close() }
        }
        return result
    }
}

enum Simplify {

    /// Whether a curve lies within `tolerance` of its chord: its control
    /// points do, and so does all of it, inside their hull.
    @inline(__always)
    static func isFlat(_ curve: BezierCurve, _ tolerance: Double) -> Bool {
        curve.order == .line
            || distance(curve.control1, curve.from, curve.to) <= tolerance
            && distance(curve.control2, curve.from, curve.to) <= tolerance
    }

    @inline(__always)
    static func distance(_ p: Point, _ a: Point, _ b: Point) -> Double {
        let ab = b - a
        let length = ab.lengthSquared
        guard length > 0 else { return p.distance(to: a) }
        let t = max(0, min(1, (p - a).dot(ab) / length))
        return p.distance(to: a + ab * t)
    }

    /// Marks the vertices Ramer–Douglas–Peucker keeps: both ends, and, with
    /// `split`, that vertex too.
    static func reduce(_ points: [Point], _ tolerance: Double, keep: inout [Bool], stack: inout [(Int, Int)], split: Int?) {
        keep.removeAll(keepingCapacity: true)
        keep.append(contentsOf: repeatElement(false, count: points.count))
        let last = points.count - 1
        keep[0] = true
        keep[last] = true
        stack.removeAll(keepingCapacity: true)
        if let split, split > 0, split < last {
            keep[split] = true
            stack.append((0, split))
            stack.append((split, last))
        } else {
            stack.append((0, last))
        }
        while let (first, end) = stack.popLast() {
            guard end - first > 1 else { continue }
            var far = -1
            var best = tolerance
            for i in (first + 1)..<end {
                let d = distance(points[i], points[first], points[end])
                if d > best {
                    best = d
                    far = i
                }
            }
            guard far >= 0 else { continue }
            keep[far] = true
            stack.append((first, far))
            stack.append((far, end))
        }
    }
}
