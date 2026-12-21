//
//  BezierPath+Corners.swift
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

//  Rounded corners. Wherever two segments meet at an angle, both are cut
//  back by the distance a circle of the radius would touch them at,
//  r·tan(θ/2) for a turn of θ, and a cubic arc joins the cuts along their
//  tangents. Between straight lines that arc is the circle's own (to within
//  0.03% of the radius); on curves it is the arc through the cut points. A
//  cut never takes more than half a segment, so tight corners get the
//  largest radius that fits.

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

    /// The path with each corner rounded to `radius`, or as near it as the
    /// segments either side allow. Smooth joins, and an open subpath's
    /// ends, are kept as they are.
    func roundedCorners(radius: Double) -> BezierPath {
        guard radius > 0 else { return BezierPath(copying: self) }
        var path = BezierPath(capacity: segments.count * 2)
        var curves: [BezierCurve] = []
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                Corners.round(curves, closed: false, radius: radius, into: &path)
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
                Corners.round(curves, closed: true, radius: radius, into: &path)
                curves.removeAll(keepingCapacity: true)
                current = start
            }
        }
        Corners.round(curves, closed: false, radius: radius, into: &path)
        return path
    }
}

enum Corners {

    /// Turns smaller than this, in radians, are smooth joins.
    static let smooth = 1e-6

    static func round(_ curves: [BezierCurve], closed: Bool, radius: Double, into path: inout BezierPath) {
        let n = curves.count
        guard n > 0 else { return }
        let lengths = curves.map { $0.length() }
        // The cut either side of each joint: joint j is where curve j
        // starts, after curve j - 1.
        var cut = [Double](repeating: 0, count: n)
        for j in 0..<n where closed || j > 0 {
            let before = curves[(j + n - 1) % n]
            let after = curves[j]
            let a = before.tangent(at: 1)
            let b = after.tangent(at: 0)
            let turn = atan2(a.cross(b), a.dot(b))
            guard abs(turn) > smooth, abs(turn) < .pi - smooth else { continue }
            let limit = min(lengths[(j + n - 1) % n], lengths[j]) / 2
            cut[j] = min(radius * tan(abs(turn) / 2), limit)
        }

        // Each curve trimmed by the cuts at its ends.
        // Each piece with the tangents its curve has where it was cut, which
        // a piece cut down to a point no longer has.
        var pieces: [(curve: BezierCurve, start: Point, end: Point)] = []
        pieces.reserveCapacity(n)
        for k in 0..<n {
            let curve = curves[k]
            let startCut = cut[k]
            let endCut = closed || k + 1 < n ? cut[(k + 1) % n] : 0
            let t0 = startCut > 0 ? curve.parameter(atLength: startCut) : 0
            let t1 = endCut > 0 ? curve.parameter(atLength: lengths[k] - endCut) : 1
            let piece = t0 == 0 && t1 == 1 ? curve : curve.split(from: t0, to: max(t1, t0))
            pieces.append((piece, curve.tangent(at: t0), curve.tangent(at: max(t1, t0))))
        }

        path.move(to: pieces[0].curve.from)
        for k in 0..<n {
            let piece = pieces[k].curve
            if !piece.isPoint { path.append(piece.segment) }
            let next = k + 1
            guard next < n || closed else { break }
            let j = next % n
            if cut[j] > 0 {
                appendArc(from: piece.to, pieces[k].end, to: pieces[j].curve.from, pieces[j].start, into: &path)
            }
        }
        if closed { path.close() }
    }

    /// A cubic leaving `p0` along `t0` and arriving at `p3` along `t3`, as
    /// a circular arc would between lines along those tangents.
    static func appendArc(from p0: Point, _ t0: Point, to p3: Point, _ t3: Point, into path: inout BezierPath) {
        let turn = abs(atan2(t0.cross(t3), t0.dot(t3)))
        let chord = p0.distance(to: p3)
        guard chord > 0 else { return }
        let half = sin(turn / 2)
        guard half > 1e-12 else {
            path.line(to: p3)
            return
        }
        let radius = chord / (2 * half)
        let handle = 4.0 / 3.0 * tan(turn / 4) * radius
        path.curve(to: p3, control1: p0 + t0 * handle, control2: p3 - t3 * handle)
    }
}
