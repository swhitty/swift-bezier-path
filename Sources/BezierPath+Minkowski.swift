//
//  BezierPath+Minkowski.swift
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

//  Minkowski sums and differences of a pattern swept along a path, as
//  Clipper2's MinkowskiSum and MinkowskiDiff, keeping the path's curves.
//
//  The pattern is normalized and flattened to polygons. Every point a
//  moving pattern covers is either inside its first copy or crossed by one
//  of its edges, so the sum is the union of a copy at the start of each
//  subpath and the ribbons each edge sweeps along each curve. A curve
//  moved by a pattern vertex is still a Bézier curve, so the ribbons'
//  sides are exact. Each curve is split where an edge's sweep turns back,
//  so every ribbon covers each point once; turned counter-clockwise, they
//  are all unioned at once under the non-zero rule.

public extension SegmentContainer where Self: ~Copyable {

    /// The area covered by `pattern` as its origin moves along every line
    /// and curve of this path, closed subpaths' outlines included but not
    /// their insides (union with the path for those). The pattern's curves
    /// are flattened to within `accuracy`; this path's stay curves.
    func minkowskiSum(_ pattern: borrowing some SegmentContainer & ~Copyable, accuracy: Double = 0.01) -> BezierPath {
        Minkowski.run(self, pattern, reflected: false, accuracy: accuracy)
    }

    /// The Minkowski sum with the pattern reflected through its origin: the
    /// points from which the pattern, placed there, meets this path.
    func minkowskiDifference(_ pattern: borrowing some SegmentContainer & ~Copyable, accuracy: Double = 0.01) -> BezierPath {
        Minkowski.run(self, pattern, reflected: true, accuracy: accuracy)
    }
}

enum Minkowski {

    static func run(
        _ path: borrowing some SegmentContainer & ~Copyable, _ pattern: borrowing some SegmentContainer & ~Copyable, reflected: Bool, accuracy: Double
    ) -> BezierPath {
        let polygons = polygons(pattern, reflected: reflected, accuracy: accuracy)
        guard !polygons.isEmpty else { return BezierPath() }
        let edgeCount = polygons.reduce(0) { $0 + $1.count }

        // One convex polygon sweeps each piece as one loop.
        let convex = polygons.count == 1 && isConvex(polygons[0])
        var shapes = BezierPath(capacity: path.segments.count * (convex ? edgeCount + 4 : edgeCount * 5))
        var ribbon: [BezierCurve] = []
        var cuts: [Double] = []
        RectClip.forEachSubpath(path, closing: false) { curves, _ in
            // The first copy, which a convex sweep holds already.
            let start = curves[0].from
            for polygon in polygons where !convex {
                shapes.move(to: polygon[0] + start)
                for k in 1..<polygon.count { shapes.line(to: polygon[k] + start) }
                shapes.close()
            }
            for curve in curves {
                // Split once where any edge's sweep turns back, so ribbons
                // sharing a side share exactly the same pieces.
                cuts.removeAll(keepingCapacity: true)
                if curve.order != .line {
                    for polygon in polygons {
                        for k in polygon.indices {
                            appendTurns(curve, polygon[k + 1 < polygon.count ? k + 1 : 0] - polygon[k], into: &cuts)
                        }
                    }
                    cuts.sort()
                }
                var t0 = 0.0
                for k in 0...cuts.count {
                    let t1 = k < cuts.count ? cuts[k] : 1.0
                    guard t1 - t0 > 1e-9 else { continue }
                    var piece = t0 == 0 && t1 == 1 ? curve : curve.split(from: t0, to: t1)
                    // A straight piece as a line, so ribbons overlapping
                    // along it meet as lines do.
                    if piece.order != .line, Simplify.isFlat(piece, 1e-12 * piece.controlScaleExtent) {
                        piece = BezierCurve(from: piece.from, to: piece.to)
                    }
                    if convex {
                        appendSweep(piece, polygons[0], into: &shapes)
                    } else {
                        for polygon in polygons {
                            for v in polygon.indices {
                                appendRibbon(piece, polygon[v], polygon[v + 1 < polygon.count ? v + 1 : 0], into: &shapes, scratch: &ribbon)
                            }
                        }
                    }
                    t0 = t1
                }
            }
        }
        return shapes.normalized(fillRule: .nonZero)
    }

    /// The pattern's loops as polygons with counter-clockwise outers, each
    /// curve flattened to within `accuracy`.
    static func polygons(_ pattern: borrowing some SegmentContainer & ~Copyable, reflected: Bool, accuracy: Double) -> [[Point]] {
        let normalized = pattern.normalized()
        let sign = reflected ? -1.0 : 1.0
        var polygons: [[Point]] = []
        RectClip.forEachSubpath(normalized, closing: true) { curves, _ in
            var polygon: [Point] = []
            for curve in curves {
                polygon.append(curve.from * sign)
                guard curve.order != .line else { continue }
                // Chords of 1/n of the parameter stray at most ⅛·max|B″|/n²,
                // and |B″| ≤ 6 × the largest second difference.
                let d1 = curve.from - curve.control1 * 2 + curve.control2
                let d2 = curve.control1 - curve.control2 * 2 + curve.to
                let m = max(d1.length, d2.length)
                let n = max(1, min(1024, Int((0.75 * m / max(accuracy, 1e-12)).squareRoot().rounded(.up))))
                for k in 1..<n { polygon.append(curve.point(at: Double(k) / Double(n)) * sign) }
            }
            if polygon.count >= 3 { polygons.append(polygon) }
        }
        return polygons
    }

    /// Whether a counter-clockwise polygon turns left, or runs straight, at
    /// every vertex.
    static func isConvex(_ polygon: [Point]) -> Bool {
        let n = polygon.count
        for k in 0..<n {
            let a = polygon[k]
            let b = polygon[(k + 1) % n]
            let c = polygon[(k + 2) % n]
            if (b - a).cross(c - b) < 0 { return false }
        }
        return true
    }

    /// The area a convex counter-clockwise polygon sweeps along a piece
    /// whose direction crosses none of its edges': bounded by the piece
    /// moved by the polygon's rightmost vertex (across the direction of
    /// travel), the polygon's front half at the end, the piece moved by its
    /// leftmost vertex, back, and the polygon's rear half at the start.
    static func appendSweep(_ piece: BezierCurve, _ polygon: [Point], into shapes: inout BezierPath) {
        var d = piece.derivative(at: 0.5)
        if d.lengthSquared == 0 { d = piece.to - piece.from }
        guard d.lengthSquared > 0 else { return }
        let left = Point(x: -d.y, y: d.x)
        var (l, r) = (0, 0)
        var (best, worst) = (-Double.infinity, Double.infinity)
        for k in polygon.indices {
            let s = polygon[k].dot(left)
            if s > best { best = s; l = k }
            if s < worst { worst = s; r = k }
        }
        let n = polygon.count
        let right = moved(piece, by: polygon[r])
        shapes.move(to: right.from)
        shapes.append(right.segment)
        // Round the front, counter-clockwise from right to left.
        var k = r
        while k != l {
            k = (k + 1) % n
            shapes.line(to: polygon[k] + piece.to)
        }
        shapes.append(moved(piece, by: polygon[l]).reversed().segment)
        // Round the back, from left to right.
        k = l
        while k != r {
            k = (k + 1) % n
            shapes.line(to: polygon[k] + piece.from)
        }
        shapes.close()
    }

    /// Where an edge along `e` sweeping along the curve turns back: the
    /// roots of cross(e, c′(t)), a quadratic in Bernstein form.
    static func appendTurns(_ curve: BezierCurve, _ e: Point, into cuts: inout [Double]) {
        let k0 = e.cross(curve.control1 - curve.from)
        let k1 = e.cross(curve.control2 - curve.control1)
        let k2 = e.cross(curve.to - curve.control2)
        let found = Polynomial.quadraticRoots(k0 - 2 * k1 + k2, 2 * (k1 - k0), k0)
        for i in 0..<found.count where found[i] > 1e-9 && found[i] < 1 - 1e-9 {
            cuts.append(found[i])
        }
    }

    fileprivate static func appendRibbon(_ piece: BezierCurve, _ a: Point, _ b: Point, into shapes: inout BezierPath, scratch: inout [BezierCurve]) {
        let side = moved(piece, by: a)
        let other = moved(piece, by: b).reversed()
        scratch.removeAll(keepingCapacity: true)
        scratch.append(side)
        scratch.append(BezierCurve(from: side.to, to: other.from))
        scratch.append(other)
        scratch.append(BezierCurve(from: other.to, to: side.from))
        var area = 0.0
        for curve in scratch { area += curve.signedAreaContribution }
        let scale = max(abs(b.x - a.x) + abs(b.y - a.y), 1e-300) * max(piece.controlScaleExtent, 1e-300)
        guard abs(area) > 1e-12 * scale else { return }
        if area > 0 {
            shapes.move(to: side.from)
            shapes.append(side.segment)
            shapes.line(to: other.from)
            shapes.append(other.segment)
        } else {
            // Turned counter-clockwise.
            shapes.move(to: other.to)
            shapes.append(other.reversed().segment)
            shapes.line(to: side.to)
            shapes.append(side.reversed().segment)
        }
        shapes.close()
    }

    @inline(__always)
    static func moved(_ curve: BezierCurve, by v: Point) -> BezierCurve {
        BezierCurve(order: curve.order, from: curve.from + v, control1: curve.control1 + v, control2: curve.control2 + v, to: curve.to + v)
    }
}
