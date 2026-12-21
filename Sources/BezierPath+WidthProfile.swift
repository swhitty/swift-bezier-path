//
//  BezierPath+WidthProfile.swift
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

//  Variable-width strokes, as a vector editor's width tool or a pressure-
//  sensitive brush draws them. The width follows a profile of stops along
//  each subpath's length, interpolated without overshoot (Steffen's monotone
//  cubic), so it never dips below the stops either side.
//
//  Each side is sampled densely, the centre point moved out along the
//  normal by half the width there, with round joins on the outside of
//  corners and the inside passing through the vertex as constant strokes
//  do. Caps close the ends, the whole outline is fitted with cubics, and
//  normalizing it removes where it overlaps itself.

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

/// Widths along a stroke: stops at fractions of each subpath's length, from
/// 0 at its start to 1 at its end.
public struct WidthProfile: Hashable, Sendable {

    public struct Stop: Hashable, Sendable {
        public var position: Double
        public var width: Double

        public init(position: Double, width: Double) {
            self.position = position
            self.width = width
        }
    }

    public private(set) var stops: [Stop]
    private var slopes: [Double]

    /// Stops in any order; widths below zero count as zero.
    public init(_ stops: [Stop]) {
        var sorted = stops.map { Stop(position: min(max($0.position, 0), 1), width: max($0.width, 0)) }
        sorted.sort { $0.position < $1.position }
        var unique: [Stop] = []
        for stop in sorted where unique.last?.position != stop.position { unique.append(stop) }
        self.stops = unique
        self.slopes = Self.slopes(unique)
    }

    /// One width all along.
    public static func constant(_ width: Double) -> WidthProfile {
        WidthProfile([Stop(position: 0, width: width)])
    }

    /// From `start` to `middle` halfway and on to `end`: a brush stroke.
    public static func tapered(start: Double = 0, middle: Double, end: Double = 0) -> WidthProfile {
        WidthProfile([Stop(position: 0, width: start), Stop(position: 0.5, width: middle), Stop(position: 1, width: end)])
    }

    /// The width a fraction of the way along.
    public func width(at position: Double) -> Double {
        guard let first = stops.first else { return 0 }
        if position <= first.position { return first.width }
        let last = stops[stops.count - 1]
        if position >= last.position { return last.width }
        var lo = 0
        var hi = stops.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if stops[mid].position <= position { lo = mid } else { hi = mid }
        }
        let (a, b) = (stops[lo], stops[hi])
        let h = b.position - a.position
        let s = (position - a.position) / h
        // Cubic Hermite with Steffen's slopes.
        let s2 = s * s
        let s3 = s2 * s
        return (2 * s3 - 3 * s2 + 1) * a.width + (s3 - 2 * s2 + s) * h * slopes[lo]
            + (-2 * s3 + 3 * s2) * b.width + (s3 - s2) * h * slopes[hi]
    }

    /// The largest width anywhere.
    var maximum: Double {
        var result = 0.0
        for stop in stops { result = max(result, stop.width) }
        return result
    }

    fileprivate static func slopes(_ stops: [Stop]) -> [Double] {
        let n = stops.count
        guard n > 1 else { return [Double](repeating: 0, count: n) }
        var h = [Double](repeating: 0, count: n - 1)
        var secant = [Double](repeating: 0, count: n - 1)
        for k in 0..<(n - 1) {
            h[k] = stops[k + 1].position - stops[k].position
            secant[k] = (stops[k + 1].width - stops[k].width) / h[k]
        }
        var m = [Double](repeating: 0, count: n)
        for k in 1..<(n - 1) {
            let p = (secant[k - 1] * h[k] + secant[k] * h[k - 1]) / (h[k - 1] + h[k])
            let sign = (secant[k - 1] > 0 ? 1.0 : secant[k - 1] < 0 ? -1 : 0) + (secant[k] > 0 ? 1.0 : secant[k] < 0 ? -1 : 0)
            m[k] = sign * min(abs(secant[k - 1]), abs(secant[k]), 0.5 * abs(p))
        }
        // Flat ends: a profile comes to rest at its first and last stops.
        return m
    }
}

public extension SegmentContainer where Self: ~Copyable {

    /// The area a stroke paints whose width varies along each subpath as
    /// `widths` says, as a path without crossings or overlaps. Corners are
    /// joined round. `accuracy` bounds how far the outline strays.
    func stroked(widths: WidthProfile, lineCap: BezierPath.LineCap = .round, accuracy: Double = 0.01) -> BezierPath {
        guard widths.maximum > 0 else { return BezierPath() }
        var outline = BezierPath()
        var curves: [BezierCurve] = []
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                VariableStroke.add(curves, closed: false, widths: widths, cap: lineCap, accuracy: accuracy, into: &outline)
                curves.removeAll(keepingCapacity: true)
                current = p
                start = p
            case let .line(to: p):
                let curve = BezierCurve(from: current, to: p)
                if !curve.isPoint { curves.append(curve) }
                current = p
            case let .quadCurve(to: p, control: c):
                let curve = BezierCurve(from: current, control: c, to: p)
                if !curve.isPoint { curves.append(curve) }
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                let curve = BezierCurve(from: current, control1: c1, control2: c2, to: p)
                if !curve.isPoint { curves.append(curve) }
                current = p
            case .close:
                if current != start { curves.append(BezierCurve(from: current, to: start)) }
                VariableStroke.add(curves, closed: true, widths: widths, cap: lineCap, accuracy: accuracy, into: &outline)
                curves.removeAll(keepingCapacity: true)
                current = start
            }
        }
        VariableStroke.add(curves, closed: false, widths: widths, cap: lineCap, accuracy: accuracy, into: &outline)
        return outline.normalized(fillRule: .nonZero)
    }
}

enum VariableStroke {

    /// Adds one subpath's outline: a loop round an open one, or the two
    /// sides of a closed one, the inner reversed.
    static func add(_ curves: [BezierCurve], closed: Bool, widths: WidthProfile, cap: BezierPath.LineCap, accuracy: Double, into outline: inout BezierPath) {
        guard !curves.isEmpty else { return }
        let lengths = curves.map { $0.length() }
        var total = 0.0
        for length in lengths { total += length }
        guard total > 0 else { return }
        let tolerance = max(accuracy, 1e-9) * 0.5

        // Samples along the centre: point, normal, half-width, and corners
        // between curves, where the normal turns.
        var left: [Point] = []
        var right: [Point] = []
        var before = 0.0
        for (k, curve) in curves.enumerated() {
            if k > 0 || closed {
                let previous = curves[(k + curves.count - 1) % curves.count]
                let half = widths.width(at: before / total) / 2
                join(at: curve.from, from: previous.normal(at: 1), to: curve.normal(at: 0), half: half, tolerance: tolerance, left: &left, right: &right)
            }
            let steps = sampleCount(curve, widths: widths, from: before / total, to: (before + lengths[k]) / total, tolerance: tolerance)
            for step in 0...steps {
                let t = Double(step) / Double(steps)
                // Position by length, approximated by parameter within a
                // curve: widths change slowly against the sampling.
                let position = (before + lengths[k] * t) / total
                let half = widths.width(at: position) / 2
                let p = curve.point(at: t)
                let n = curve.normal(at: t)
                left.append(p + n * half)
                right.append(p - n * half)
            }
            before += lengths[k]
        }

        if closed {
            // Two loops: the left side, and the right reversed.
            Fit.append(left, tolerance: tolerance, closed: true, cornerAngle: .pi / 3, to: &outline)
            Fit.append(right.reversed(), tolerance: tolerance, closed: true, cornerAngle: .pi / 3, to: &outline)
            return
        }
        var points: [Point] = []
        points.reserveCapacity(left.count + right.count + 64)
        points += left
        let last = curves[curves.count - 1]
        appendCap(cap, at: last.to, direction: last.tangent(at: 1), half: widths.width(at: 1) / 2, tolerance: tolerance, into: &points)
        points += right.reversed()
        let first = curves[0]
        appendCap(cap, at: first.from, direction: -first.tangent(at: 0), half: widths.width(at: 0) / 2, tolerance: tolerance, into: &points)
        Fit.append(points, tolerance: tolerance, closed: true, cornerAngle: .pi / 3, to: &outline)
    }

    /// Samples for a curve: enough that its flattening and the width's
    /// change between samples both stay within the tolerance.
    fileprivate static func sampleCount(_ curve: BezierCurve, widths: WidthProfile, from p0: Double, to p1: Double, tolerance: Double) -> Int {
        var steps = max(curve.flatteningSteps(tolerance: tolerance), 4)
        // The width's own curvature: check its midpoint against a straight
        // line between the ends.
        let w0 = widths.width(at: p0)
        let w1 = widths.width(at: p1)
        let wm = widths.width(at: (p0 + p1) / 2)
        let bend = abs(wm - (w0 + w1) / 2)
        if bend > tolerance {
            steps = max(steps, Int((bend / tolerance).squareRoot() * 4) + 1)
        }
        // Wide strokes magnify the centre's turning on the outside.
        let maximum = max(w0, w1, wm) / 2
        if maximum > 0 {
            let turn = abs(curve.tangent(at: 0).cross(curve.tangent(at: 1))) + (1 - curve.tangent(at: 0).dot(curve.tangent(at: 1)))
            steps = max(steps, Int((maximum * turn / tolerance).squareRoot()) + 1)
        }
        return min(steps, 4096)
    }

    /// A corner between curves: round on its outside, through the vertex
    /// on its inside.
    fileprivate static func join(at vertex: Point, from n0: Point, to n1: Point, half: Double, tolerance: Double, left: inout [Point], right: inout [Point]) {
        let turn = atan2(n0.cross(n1), n0.dot(n1))
        guard abs(turn) > 1e-9, half > 0 else { return }
        // Turning left, the outside is on the right: the normals' far side.
        let side = turn > 0 ? -half : half
        let steps = max(Int((abs(turn) * (half / tolerance).squareRoot()).rounded(.up)), 2)
        var arc: [Point] = []
        for step in 0...steps {
            let a = Double(step) / Double(steps) * turn
            let n = Point(x: n0.x * cos(a) - n0.y * sin(a), y: n0.x * sin(a) + n0.y * cos(a))
            arc.append(vertex + n * side)
        }
        if turn > 0 {
            right += arc
            left.append(vertex)
        } else {
            left += arc
            right.append(vertex)
        }
    }

    /// The cap round an end: `direction` points away from the stroke, and
    /// the points run from the left side to the right.
    fileprivate static func appendCap(_ cap: BezierPath.LineCap, at end: Point, direction: Point, half: Double, tolerance: Double, into points: inout [Point]) {
        guard half > 0 else { return }
        let normal = Point(x: -direction.y, y: direction.x)
        switch cap {
        case .butt:
            break
        case .square:
            points.append(end + normal * half + direction * half)
            points.append(end - normal * half + direction * half)
        case .round:
            let steps = max(Int((Double.pi * (half / tolerance).squareRoot()).rounded(.up)), 4)
            for step in 1..<steps {
                let a = Double(step) / Double(steps) * .pi
                points.append(end + normal * (half * cos(a)) + direction * (half * sin(a)))
            }
        }
    }
}
