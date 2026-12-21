//
//  BezierPath+Fit.swift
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

//  Turning points into curves.
//
//  - `fitting(_:tolerance:)` approximates points with as few cubics as stay
//    within `tolerance` of them all: Schneider's algorithm (Graphics Gems,
//    1990). Chord-length parameters, least-squares handle lengths along
//    fixed end tangents, Newton reparameterisation while the error is near,
//    and a split at the worst point, with a shared tangent there, when not.
//  - `catmullRom(through:)` interpolates every point with a Catmull–Rom
//    spline turned into cubics: centripetal by default, which neither cusps
//    nor loops within a segment (Yuksel, Schaefer and Keyser, 2011).
//  - `monotone(through:)` interpolates a line graph's points without
//    overshooting: between two points the curve never leaves their range of
//    y, so a monotone run of data stays monotone (Steffen, 1990).

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WASILibc)
import WASILibc
#elseif canImport(Android)
import Android
#elseif canImport(ucrt)
import ucrt
#endif

public extension SegmentContainer where Self: ~Copyable {

    /// Each subpath's points fitted with cubics, as `fitting(_:tolerance:)`
    /// does: a polyline, such as a stroke drawn by hand, made smooth. Curves
    /// in the path are flattened first.
    func fitted(tolerance: Double, cornerAngle: Double? = nil) -> BezierPath {
        var path = BezierPath()
        var points: [Point] = []
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                Fit.append(points, tolerance: tolerance, closed: false, cornerAngle: cornerAngle, to: &path)
                points.removeAll(keepingCapacity: true)
                current = p
                start = p
            case let .line(to: p):
                if points.isEmpty { points.append(current) }
                points.append(p)
                current = p
            case let .quadCurve(to: p, control: c):
                if points.isEmpty { points.append(current) }
                Fit.flatten(BezierCurve(from: current, control: c, to: p), tolerance: tolerance * 0.25, into: &points)
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                if points.isEmpty { points.append(current) }
                Fit.flatten(BezierCurve(from: current, control1: c1, control2: c2, to: p), tolerance: tolerance * 0.25, into: &points)
                current = p
            case .close:
                Fit.append(points, tolerance: tolerance, closed: true, cornerAngle: cornerAngle, to: &path)
                points.removeAll(keepingCapacity: true)
                current = start
            }
        }
        Fit.append(points, tolerance: tolerance, closed: false, cornerAngle: cornerAngle, to: &path)
        return path
    }
}

public extension BezierPath {

    /// How a Catmull–Rom spline spaces its knots: by 1, by the square root
    /// of the distance between points, or by the distance.
    enum CatmullRomParameterization: Sendable {
        case uniform
        case centripetal
        case chordal
    }

    /// The fewest cubics that pass within `tolerance` of every point, in
    /// order. Where the polyline turns by more than `cornerAngle` radians
    /// the curve keeps a corner; elsewhere curves join smoothly. A closed
    /// fit comes back round to its first point.
    static func fitting(_ points: [Point], tolerance: Double, closed: Bool = false, cornerAngle: Double? = nil) -> BezierPath {
        var path = BezierPath()
        Fit.append(points, tolerance: tolerance, closed: closed, cornerAngle: cornerAngle, to: &path)
        return path
    }

    /// A smooth curve through every point: a Catmull–Rom spline as cubics.
    /// An open spline's ends continue straight on from their neighbours.
    static func catmullRom(through points: [Point], closed: Bool = false, parameterization: CatmullRomParameterization = .centripetal) -> BezierPath {
        var p: [Point] = []
        p.reserveCapacity(points.count)
        for point in points where p.last != point { p.append(point) }
        if closed && p.count > 1 && p[0] == p[p.count - 1] { p.removeLast() }
        var path = BezierPath(capacity: p.count + 2)
        guard let first = p.first else { return path }
        path.move(to: first)
        let n = p.count
        guard n > 1 else { return path }
        if n == 2 && !closed {
            path.line(to: p[1])
            return path
        }
        func point(_ i: Int) -> Point {
            if closed { return p[(i + n) % n] }
            if i < 0 { return p[0] * 2 - p[1] }
            if i >= n { return p[n - 1] * 2 - p[n - 2] }
            return p[i]
        }
        func knot(_ a: Point, _ b: Point) -> Double {
            switch parameterization {
            case .uniform: 1
            case .centripetal: a.distance(to: b).squareRoot()
            case .chordal: a.distance(to: b)
            }
        }
        for i in 0..<(closed ? n : n - 1) {
            let (p0, p1, p2, p3) = (point(i - 1), point(i), point(i + 1), point(i + 2))
            let (d1, d2, d3) = (knot(p0, p1), knot(p1, p2), knot(p2, p3))
            var c1 = p1 + (p2 - p0) * (1.0 / 6.0)
            var c2 = p2 - (p3 - p1) * (1.0 / 6.0)
            if d1 > 0 && d2 > 0 {
                c1 = (p2 * (d1 * d1) - p0 * (d2 * d2) + p1 * (2 * d1 * d1 + 3 * d1 * d2 + d2 * d2)) * (1 / (3 * d1 * (d1 + d2)))
            }
            if d3 > 0 && d2 > 0 {
                c2 = (p1 * (d3 * d3) - p3 * (d2 * d2) + p2 * (2 * d3 * d3 + 3 * d3 * d2 + d2 * d2)) * (1 / (3 * d3 * (d3 + d2)))
            }
            path.curve(to: p2, control1: c1, control2: c2)
        }
        if closed { path.close() }
        return path
    }

    /// A smooth curve through a line graph's points, ordered by increasing
    /// x, that never overshoots: between two points it stays within their
    /// range of y, and where the data rise or fall throughout, so does the
    /// curve. Steps where x does not increase are drawn straight.
    static func monotone(through points: [Point]) -> BezierPath {
        var path = BezierPath(capacity: points.count + 1)
        guard let first = points.first else { return path }
        path.move(to: first)
        let n = points.count
        guard n > 1 else { return path }
        // Secant slopes, and Steffen's tangents from them.
        var h = [Double](repeating: 0, count: n - 1)
        var s = [Double](repeating: 0, count: n - 1)
        for k in 0..<(n - 1) {
            h[k] = points[k + 1].x - points[k].x
            s[k] = h[k] > 0 ? (points[k + 1].y - points[k].y) / h[k] : 0
        }
        var m = [Double](repeating: 0, count: n)
        for k in 1..<max(n - 1, 1) where h[k - 1] > 0 && h[k] > 0 {
            let p = (s[k - 1] * h[k] + s[k] * h[k - 1]) / (h[k - 1] + h[k])
            let sign = (s[k - 1] > 0 ? 1.0 : s[k - 1] < 0 ? -1 : 0) + (s[k] > 0 ? 1.0 : s[k] < 0 ? -1 : 0)
            m[k] = sign * min(abs(s[k - 1]), abs(s[k]), 0.5 * abs(p))
        }
        // Ends: one-sided, kept within the neighbouring secant.
        func end(_ s0: Double, _ s1: Double, _ h0: Double, _ h1: Double) -> Double {
            guard h0 > 0 else { return 0 }
            guard h1 > 0 else { return s0 }
            let p = s0 * (1 + h0 / (h0 + h1)) - s1 * h0 / (h0 + h1)
            if p * s0 <= 0 { return 0 }
            if abs(p) > 2 * abs(s0) { return 2 * s0 }
            return p
        }
        if n == 2 {
            m[0] = s[0]
            m[1] = s[0]
        } else {
            m[0] = end(s[0], s[1], h[0], h[1])
            m[n - 1] = end(s[n - 2], s[n - 3], h[n - 2], h[n - 3])
        }
        for k in 0..<(n - 1) {
            let (a, b) = (points[k], points[k + 1])
            guard h[k] > 0 else {
                path.line(to: b)
                continue
            }
            let third = h[k] / 3
            path.curve(
                to: b,
                control1: Point(x: a.x + third, y: a.y + m[k] * third),
                control2: Point(x: b.x - third, y: b.y - m[k + 1] * third)
            )
        }
        return path
    }
}

enum Fit {

    /// Appends the fit of one run of points as a subpath.
    static func append(_ input: [Point], tolerance: Double, closed: Bool, cornerAngle: Double?, to path: inout BezierPath) {
        var points: [Point] = []
        points.reserveCapacity(input.count + 1)
        for p in input where points.last != p { points.append(p) }
        if closed && points.count > 1 && points[0] == points[points.count - 1] { points.removeLast() }
        guard let first = points.first else { return }
        let n = points.count
        if n == 1 {
            path.move(to: first)
            if closed { path.close() }
            return
        }
        if n == 2 && !closed {
            path.move(to: first)
            path.line(to: points[1])
            return
        }

        // Corners: where the polyline turns more sharply than the limit.
        var corners: [Int] = []
        if let cornerAngle {
            let limit = cos(cornerAngle)
            for i in 0..<n where closed || (i > 0 && i < n - 1) {
                let a = (points[i] - points[(i + n - 1) % n]).normalized
                let b = (points[(i + 1) % n] - points[i]).normalized
                if a.dot(b) < limit { corners.append(i) }
            }
        }

        let error = max(tolerance, 0) * max(tolerance, 0)
        if closed {
            if let start = corners.first {
                // Runs from corner to corner, round to the first again.
                path.move(to: points[start])
                var run: [Point] = []
                for j in corners.indices {
                    let from = corners[j]
                    let to = j + 1 < corners.count ? corners[j + 1] : start + n
                    run.removeAll(keepingCapacity: true)
                    for i in from...to { run.append(points[i % n]) }
                    fitRun(run, tolerance: error, startTangent: nil, endTangent: nil, into: &path)
                }
            } else {
                // Smooth all round: one tangent where it starts and ends.
                var run = points
                run.append(points[0])
                let tangent = (points[1] - points[n - 1]).normalized
                path.move(to: points[0])
                fitRun(run, tolerance: error, startTangent: tangent, endTangent: -tangent, into: &path)
            }
            path.close()
        } else {
            path.move(to: first)
            var from = 0
            for corner in corners + [n - 1] {
                fitRun(Array(points[from...corner]), tolerance: error, startTangent: nil, endTangent: nil, into: &path)
                from = corner
            }
        }
    }

    /// Fits points from the path's current point onwards, appending cubics.
    /// `tolerance` is squared. Tangents point into the run at both ends.
    fileprivate static func fitRun(_ points: [Point], tolerance: Double, startTangent: Point?, endTangent: Point?, into path: inout BezierPath) {
        let n = points.count
        guard n > 1 else { return }
        if n == 2 {
            path.line(to: points[1])
            return
        }
        let t0 = startTangent ?? Self.endTangent(points[0], points[1], points[2])
        let t1 = endTangent ?? Self.endTangent(points[n - 1], points[n - 2], points[n - 3])
        // Each fit is measured after moving the parameters towards the
        // nearest points on it, which is close to the true distance.
        var parameters = chordLengths(points)
        var curve = generate(points, parameters, t0, t1)
        reparameterize(points, &parameters, curve)
        var (worst, split) = maxError(points, parameters, curve)
        if worst <= tolerance {
            path.append(curve.segment)
            return
        }
        // Refit a few times when the error is within four times the
        // tolerance. Refining a poor fit only moves its worst point away
        // from where splitting helps most, so split those straight away.
        if worst <= tolerance * 16 {
            for _ in 0..<4 {
                curve = generate(points, parameters, t0, t1)
                reparameterize(points, &parameters, curve)
                (worst, split) = maxError(points, parameters, curve)
                if worst <= tolerance {
                    path.append(curve.segment)
                    return
                }
            }
        }
        if n == 3 {
            // Nothing between to split at: two lines.
            path.line(to: points[1])
            path.line(to: points[2])
            return
        }
        split = min(max(split, 1), n - 2)
        var center = points[split - 1] - points[split + 1]
        if center.lengthSquared == 0 { center = (points[split - 1] - points[split]) }
        let tangent = center.normalized
        fitRun(Array(points[0...split]), tolerance: tolerance, startTangent: t0, endTangent: tangent, into: &path)
        fitRun(Array(points[split...]), tolerance: tolerance, startTangent: -tangent, endTangent: t1, into: &path)
    }

    /// The direction a parabola through three points by chord length
    /// leaves the first, or the first chord's where that turns back.
    fileprivate static func endTangent(_ p0: Point, _ p1: Point, _ p2: Point) -> Point {
        let chord = (p1 - p0).normalized
        let a = p0.distance(to: p1)
        let b = p1.distance(to: p2)
        guard a > 0, b > 0 else { return chord }
        let derivative = p0 * (-(2 * a + b) / (a * (a + b))) + p1 * ((a + b) / (a * b)) - p2 * (a / (b * (a + b)))
        let tangent = derivative.normalized
        return tangent.dot(chord) > 0.5 ? tangent : chord
    }

    fileprivate static func chordLengths(_ points: [Point]) -> [Double] {
        var u = [Double](repeating: 0, count: points.count)
        for i in 1..<points.count { u[i] = u[i - 1] + points[i].distance(to: points[i - 1]) }
        let total = u[points.count - 1]
        guard total > 0 else { return u }
        for i in 1..<points.count { u[i] /= total }
        u[points.count - 1] = 1
        return u
    }

    /// The cubic from the first to the last point along the end tangents,
    /// its handle lengths fitted by least squares.
    fileprivate static func generate(_ points: [Point], _ u: [Double], _ t0: Point, _ t1: Point) -> BezierCurve {
        let first = points[0]
        let last = points[points.count - 1]
        var c00 = 0.0, c01 = 0.0, c11 = 0.0, x0 = 0.0, x1 = 0.0
        for i in points.indices {
            let t = u[i]
            let mt = 1 - t
            let b0 = mt * mt * mt, b1 = 3 * t * mt * mt, b2 = 3 * t * t * mt, b3 = t * t * t
            let a0 = t0 * b1
            let a1 = t1 * b2
            c00 += a0.dot(a0)
            c01 += a0.dot(a1)
            c11 += a1.dot(a1)
            let rest = points[i] - (first * (b0 + b1) + last * (b2 + b3))
            x0 += a0.dot(rest)
            x1 += a1.dot(rest)
        }
        let det = c00 * c11 - c01 * c01
        var alpha0 = 0.0, alpha1 = 0.0
        if abs(det) > 1e-12 * max(c00 * c11, 1e-300) {
            alpha0 = (x0 * c11 - x1 * c01) / det
            alpha1 = (c00 * x1 - c01 * x0) / det
        }
        let chord = first.distance(to: last)
        let small = chord * 1e-6
        // Handles that vanish or point backwards: a third of the chord.
        if alpha0 < small || alpha1 < small {
            alpha0 = chord / 3
            alpha1 = chord / 3
        }
        return BezierCurve(from: first, control1: first + t0 * alpha0, control2: last + t1 * alpha1, to: last)
    }

    /// The largest squared distance from a point to the curve at its
    /// parameter, and which point.
    fileprivate static func maxError(_ points: [Point], _ u: [Double], _ curve: BezierCurve) -> (Double, Int) {
        var worst = 0.0
        var index = points.count / 2
        for i in 1..<(points.count - 1) {
            let d = (curve.point(at: u[i]) - points[i]).lengthSquared
            if d >= worst {
                worst = d
                index = i
            }
        }
        return (worst, index)
    }

    /// One Newton step per point towards its nearest point on the curve.
    fileprivate static func reparameterize(_ points: [Point], _ u: inout [Double], _ curve: BezierCurve) {
        for i in 1..<(points.count - 1) {
            let t = u[i]
            let d = curve.point(at: t) - points[i]
            let d1 = curve.derivative(at: t)
            let d2 = curve.secondDerivative(at: t)
            let denominator = d1.dot(d1) + d.dot(d2)
            guard denominator != 0 else { continue }
            u[i] = min(max(t - d.dot(d1) / denominator, 0), 1)
        }
    }

    /// Points along a curve, its start left out, within `tolerance`.
    static func flatten(_ curve: BezierCurve, tolerance: Double, into points: inout [Point]) {
        let steps = max(curve.flatteningSteps(tolerance: max(tolerance, 1e-9)), 1)
        for k in 1..<steps { points.append(curve.point(at: Double(k) / Double(steps))) }
        points.append(curve.to)
    }
}
