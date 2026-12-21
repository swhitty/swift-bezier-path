//
//  BezierPath+Warp.swift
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

//  Bending a path through any smooth mapping of the plane: envelopes, warps
//  and perspective.
//
//  A curve's image under a mapping T is generally not a cubic, so it is
//  approximated: the cubic from T(start) to T(end) whose handles are the
//  original handles carried through T's derivative there (found by central
//  differences), which matches the image's direction at both ends. Where
//  that strays from the true image by more than the tolerance, checked
//  along the curve, the curve is halved and each half done the same way.
//  Pieces meet with matching tangents, so smooth paths stay smooth.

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

    /// The path with every point moved by `transform`, a smooth mapping of
    /// the plane, staying within `tolerance` of the true image. Straight
    /// segments the mapping keeps straight stay lines.
    func warped(tolerance: Double = 0.01, _ transform: (Point) -> Point) -> BezierPath {
        var path = BezierPath(capacity: segments.count)
        let box = bounds
        let scale = max(box.max.x - box.min.x, box.max.y - box.min.y, 1e-9)
        let tolerance = max(tolerance, 1e-12)
        let step = scale * 1e-5
        let segments = self.segments
        var current = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                path.move(to: transform(p))
                current = p
            case let .line(to: p):
                Warp.append(BezierCurve(from: current, to: p), depth: 0, transform: transform, tolerance: tolerance, step: step, into: &path)
                current = p
            case let .quadCurve(to: p, control: c):
                Warp.append(BezierCurve(from: current, control: c, to: p), depth: 0, transform: transform, tolerance: tolerance, step: step, into: &path)
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                Warp.append(BezierCurve(from: current, control1: c1, control2: c2, to: p), depth: 0, transform: transform, tolerance: tolerance, step: step, into: &path)
                current = p
            case .close:
                // The closing line, if any, mapped like any other.
                let start = subpathStart(before: i)
                if current != start { Warp.append(BezierCurve(from: current, to: start), depth: 0, transform: transform, tolerance: tolerance, step: step, into: &path) }
                path.close()
                current = start
            }
        }
        return path
    }

    /// The path fitted into `envelope`: its bounds stretched over the
    /// envelope's shape, top to top, left to left.
    func enveloped(by envelope: Envelope, tolerance: Double = 0.01) -> BezierPath {
        let box = bounds
        let width = box.max.x > box.min.x ? box.max.x - box.min.x : 1
        let height = box.max.y > box.min.y ? box.max.y - box.min.y : 1
        return warped(tolerance: tolerance) { p in
            envelope.point(u: (p.x - box.min.x) / width, v: (p.y - box.min.y) / height)
        }
    }

    /// The path bent by one of the classic warps, `bend` from -1 to 1
    /// setting how far and which way, over the path's own bounds.
    func warped(_ style: WarpStyle, bend: Double, tolerance: Double = 0.01) -> BezierPath {
        let box = bounds
        guard bend != 0, box.max.x > box.min.x || box.max.y > box.min.y else { return BezierPath(copying: self) }
        return warped(tolerance: tolerance) { p in style.map(p, in: box, bend: bend) }
    }
}

/// A shape to fit a path into: a mapping from the unit square, u across
/// from left to right and v down from top to bottom, onto the plane.
public struct Envelope: Sendable {

    private enum Kind: Sendable {
        case projective(Projective)
        case coons(top: BezierCurve, right: BezierCurve, bottom: BezierCurve, left: BezierCurve)
    }

    private let kind: Kind

    /// The unit square in perspective onto four corners: straight lines
    /// stay straight, and the far side shrinks.
    public static func perspective(topLeft: Point, topRight: Point, bottomRight: Point, bottomLeft: Point) -> Envelope {
        Envelope(kind: .projective(Projective(topLeft, topRight, bottomRight, bottomLeft)))
    }

    /// A patch bounded by four curves (a Coons patch), as a vector
    /// editor's envelope mesh: `top` and `bottom` run left to right,
    /// `left` and `right` top to bottom, meeting at the corners.
    public static func patch(top: BezierCurve, right: BezierCurve, bottom: BezierCurve, left: BezierCurve) -> Envelope {
        Envelope(kind: .coons(top: top, right: right, bottom: bottom, left: left))
    }

    /// Where the unit square's point (u, v) goes.
    public func point(u: Double, v: Double) -> Point {
        switch kind {
        case let .projective(map):
            return map.point(u, v)
        case let .coons(top, right, bottom, left):
            let across: Point = top.point(at: u) * (1 - v) + bottom.point(at: u) * v
            let down: Point = left.point(at: v) * (1 - u) + right.point(at: v) * u
            let upper: Point = top.from * ((1 - u) * (1 - v)) + top.to * (u * (1 - v))
            let lower: Point = bottom.from * ((1 - u) * v) + bottom.to * (u * v)
            return across + down - upper - lower
        }
    }
}

/// Classic warps over a path's bounds.
public enum WarpStyle: Hashable, Sendable, CaseIterable {
    /// Rows bend into concentric arcs, the middle row keeping its length.
    case arc
    /// The middle swells up and down, the ends keep their height.
    case bulge
    /// Rows ripple in one wave, like a flag.
    case flag
    /// Rows ripple in a wave that grows towards the top and bottom.
    case wave
    /// Everything pushed out from the centre, most near it.
    case inflate
    /// Turned about the centre, most at the centre and fading outwards.
    case twist

    func map(_ p: Point, in box: Rect, bend: Double) -> Point {
        let width = max(box.max.x - box.min.x, 1e-12)
        let height = max(box.max.y - box.min.y, 1e-12)
        let center = Point(x: box.min.x + width / 2, y: box.min.y + height / 2)
        let u = (p.x - box.min.x) / width
        let v = (p.y - box.min.y) / height
        switch self {
        case .arc:
            // A circle through the middle row: a full bend wraps it to a
            // half turn. y grows downwards, so a positive bend arches up.
            let radius = width / (bend * Double.pi)
            let theta = (p.x - center.x) / radius
            let r = radius + (center.y - p.y)
            return Point(x: center.x + r * sin(theta), y: center.y + radius - r * cos(theta))
        case .bulge:
            let swell = 1 + bend * sin(Double.pi * u)
            return Point(x: p.x, y: center.y + (p.y - center.y) * swell)
        case .flag:
            return Point(x: p.x, y: p.y - bend * height * 0.25 * sin(2 * Double.pi * u))
        case .wave:
            return Point(x: p.x, y: p.y - bend * height * 0.25 * sin(2 * Double.pi * u) * (2 * v - 1))
        case .inflate:
            let d = p - center
            let r2 = (d.x * d.x) / (width * width / 4) + (d.y * d.y) / (height * height / 4)
            let push = 1 + bend * 0.5 * exp(-r2)
            return center + d * push
        case .twist:
            let d = p - center
            let r2 = d.x * d.x / (width * width / 4) + d.y * d.y / (height * height / 4)
            let angle = bend * Double.pi / 2 * exp(-2 * r2)
            let (s, c) = (sin(angle), cos(angle))
            return center + Point(x: d.x * c - d.y * s, y: d.x * s + d.y * c)
        }
    }
}

/// The projective map taking the unit square's corners to four points
/// (Heckbert, 1989).
struct Projective: Sendable {
    let a, b, c, d, e, f, g, h: Double

    init(_ p0: Point, _ p1: Point, _ p2: Point, _ p3: Point) {
        // p0 = (0,0), p1 = (1,0), p2 = (1,1), p3 = (0,1).
        let sx = p0.x - p1.x + p2.x - p3.x
        let sy = p0.y - p1.y + p2.y - p3.y
        if abs(sx) < 1e-12 * max(abs(p0.x) + abs(p2.x), 1) && abs(sy) < 1e-12 * max(abs(p0.y) + abs(p2.y), 1) {
            // A parallelogram: affine.
            (a, b, c) = (p1.x - p0.x, p3.x - p0.x, p0.x)
            (d, e, f) = (p1.y - p0.y, p3.y - p0.y, p0.y)
            (g, h) = (0, 0)
        } else {
            let dx1 = p1.x - p2.x, dx2 = p3.x - p2.x
            let dy1 = p1.y - p2.y, dy2 = p3.y - p2.y
            let det = dx1 * dy2 - dx2 * dy1
            let g = (sx * dy2 - dx2 * sy) / det
            let h = (dx1 * sy - sx * dy1) / det
            (a, b, c) = (p1.x - p0.x + g * p1.x, p3.x - p0.x + h * p3.x, p0.x)
            (d, e, f) = (p1.y - p0.y + g * p1.y, p3.y - p0.y + h * p3.y, p0.y)
            (self.g, self.h) = (g, h)
        }
    }

    func point(_ u: Double, _ v: Double) -> Point {
        let w = g * u + h * v + 1
        return Point(x: (a * u + b * v + c) / w, y: (d * u + e * v + f) / w)
    }
}

/// Maps curves through a transform, halving them until the approximation
/// holds.
enum Warp {

    /// Appends the image of `curve` under `transform`.
    static func append(
        _ curve: BezierCurve, depth: Int, transform: (Point) -> Point,
        tolerance: Double, step: Double, into path: inout BezierPath
    ) {
        let a = transform(curve.from)
        let d = transform(curve.to)
        // The derivative carried through T at each end, by central
        // differences along the handle.
        func carried(_ at: Point, _ handle: Point) -> Point {
            let length = handle.length
            guard length > 0 else { return .zero }
            let h = min(step, length)
            let direction = handle * (1 / length)
            let forward = transform(at + direction * h)
            let backward = transform(at - direction * h)
            return (forward - backward) * (length / (2 * h))
        }
        let b = a + carried(curve.from, curve.control1 - curve.from)
        let c = d + carried(curve.to, curve.control2 - curve.to)
        let candidate = BezierCurve(from: a, control1: b, control2: c, to: d)

        // Does it follow the true image? Checked at several parameters.
        var worst = 0.0
        for k in 1..<8 {
            let t = Double(k) / 8
            worst = max(worst, transform(curve.point(at: t)).distance(to: candidate.point(at: t)))
        }
        if worst <= tolerance || depth >= 16 {
            if curve.order == .line && isStraight(candidate, tolerance: tolerance) {
                path.line(to: d)
            } else {
                path.curve(to: d, control1: b, control2: c)
            }
            return
        }
        let (first, second) = curve.split(at: 0.5)
        append(first, depth: depth + 1, transform: transform, tolerance: tolerance, step: step, into: &path)
        append(second, depth: depth + 1, transform: transform, tolerance: tolerance, step: step, into: &path)
    }

    /// Whether a cubic lies along its chord within `tolerance`, running
    /// forwards.
    fileprivate static func isStraight(_ curve: BezierCurve, tolerance: Double) -> Bool {
        let chord = curve.to - curve.from
        let length = chord.length
        guard length > 0 else { return true }
        let unit = chord * (1 / length)
        for p in [curve.control1, curve.control2] {
            let offset = p - curve.from
            if abs(unit.cross(offset)) > tolerance { return false }
            let along = unit.dot(offset)
            if along < -tolerance || along > length + tolerance { return false }
        }
        return true
    }
}
