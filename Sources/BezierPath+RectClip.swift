//
//  BezierPath+RectClip.swift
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

//  Clipping to an axis-aligned rectangle, much faster than a general
//  boolean: no crossings between the path's own curves need finding.
//
//  Fills are clipped Sutherland–Hodgman style, one side of the rectangle at
//  a time. Each closed subpath's curves are split where they cross the
//  side's line; stretches outside are dropped and the gap from where the
//  outline left to where it came back is bridged by a line along the side.
//  The bridge and the dropped stretch enclose nothing inside the side, so
//  every winding number inside the rectangle is kept and the result fills
//  the same area there under any fill rule.

public extension SegmentContainer where Self: ~Copyable {

    /// The fill inside `rect`, under any fill rule: within the rectangle
    /// every point keeps its winding number, and outside nothing is filled.
    /// Where the outline left the rectangle and came back, the result runs
    /// along its side instead; such edges can double back on each other,
    /// which `normalized()` tidies away.
    func clipped(to rect: Rect) -> BezierPath {
        var result = BezierPath(capacity: segments.count + 8)
        var loop: [BezierCurve] = []
        var scratch: [BezierCurve] = []
        let sides = [
            RectClip.Side(isX: true, value: rect.min.x, keepAbove: true),
            RectClip.Side(isX: true, value: rect.max.x, keepAbove: false),
            RectClip.Side(isX: false, value: rect.min.y, keepAbove: true),
            RectClip.Side(isX: false, value: rect.max.y, keepAbove: false),
        ]
        RectClip.forEachSubpath(self, closing: true) { curves, _ in
            // Wholly inside: unchanged. Wholly to one side: gone.
            var box = RectClip.Bounds()
            for curve in curves { box.add(curve) }
            if box.minX >= rect.min.x && box.maxX <= rect.max.x && box.minY >= rect.min.y && box.maxY <= rect.max.y {
                RectClip.appendLoop(curves, to: &result)
                return
            }
            if box.maxX <= rect.min.x || box.minX >= rect.max.x || box.maxY <= rect.min.y || box.minY >= rect.max.y {
                return
            }
            loop = curves
            for side in sides {
                RectClip.clip(loop, to: side, into: &scratch)
                swap(&loop, &scratch)
                if loop.isEmpty { return }
            }
            RectClip.appendLoop(loop, to: &result)
        }
        return result
    }

    /// The parts of this path's lines and curves inside `rect`, its edges
    /// included, as open subpaths (a closed subpath wholly inside stays
    /// closed).
    func lineIntersection(_ rect: Rect) -> BezierPath {
        var clipper = RectLineClipper(rect: rect, capacity: segments.count)
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        clipper.begin(after: -1, in: segments)
        for index in segments.indices {
            switch segments[index] {
            case let .move(to: p):
                clipper.finish(closed: false)
                clipper.begin(after: index, in: segments)
                current = p
                start = p
            case let .line(to: p):
                clipper.add(BezierCurve(from: current, to: p))
                current = p
            case let .quadCurve(to: p, control: c):
                clipper.add(BezierCurve(from: current, control: c, to: p))
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                clipper.add(BezierCurve(from: current, control1: c1, control2: c2, to: p))
                current = p
            case .close:
                if current != start { clipper.add(BezierCurve(from: current, to: start)) }
                current = start
                clipper.finish(closed: true)
                clipper.begin(after: index, in: segments)
            }
        }
        clipper.finish(closed: false)
        return clipper.take()
    }
}

/// Each subpath's pieces, marked inside or out, then written out as the
/// kept stretches.
private struct RectLineClipper: ~Copyable {
    let rect: Rect
    var result: BezierPath
    /// A closed subpath's pieces, held to its end so a stretch kept across
    /// its start comes out as one subpath. An open subpath's go straight
    /// out.
    var run: [(curve: BezierCurve, kept: Bool)] = []
    var closes = false
    /// Whether an open subpath's kept stretch is being written.
    var open = false

    init(rect: Rect, capacity: Int) {
        self.rect = rect
        result = BezierPath(capacity: capacity + 8)
    }

    /// Starts the subpath after segment `index`, noting whether it ends
    /// with a close.
    mutating func begin(after index: Int, in segments: Span<BezierPath.Segment>) {
        closes = false
        open = false
        var j = index + 1
        while j < segments.count {
            switch segments[j] {
            case .move: return
            case .close:
                closes = true
                return
            default: j += 1
            }
        }
    }

    mutating func add(_ curve: BezierCurve) {
        guard !curve.isPoint else { return }
        if closes {
            RectClip.appendPieces(of: curve, inside: rect, to: &run)
            return
        }
        RectClip.forEachPiece(of: curve, inside: rect) { piece, kept in
            guard kept else {
                open = false
                return
            }
            if !open {
                result.move(to: piece.from)
                open = true
            }
            result.append(piece.segment)
        }
    }

    mutating func finish(closed: Bool) {
        if !run.isEmpty { LineClip.emit(run, closed: closed, into: &result) }
        run.removeAll(keepingCapacity: true)
        open = false
    }

    consuming func take() -> BezierPath {
        result
    }
}

enum RectClip {

    /// One side of the rectangle: the half-plane where x (or y) is at least
    /// (or at most) `value`.
    struct Side {
        var isX: Bool
        var value: Double
        var keepAbove: Bool

        /// Positive inside, negative outside.
        @inline(__always)
        func signed(_ p: Point) -> Double {
            let c = isX ? p.x : p.y
            return keepAbove ? c - value : value - c
        }

        @inline(__always)
        func coordinate(_ p: Point) -> Double { isX ? p.x : p.y }

        /// The point moved onto the side's line.
        @inline(__always)
        func snapped(_ p: Point) -> Point {
            isX ? Point(x: value, y: p.y) : Point(x: p.x, y: value)
        }
    }

    struct Bounds {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity

        @inline(__always)
        mutating func add(_ curve: BezierCurve) {
            minX = Swift.min(minX, min4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x))
            maxX = Swift.max(maxX, max4(curve.from.x, curve.control1.x, curve.control2.x, curve.to.x))
            minY = Swift.min(minY, min4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y))
            maxY = Swift.max(maxY, max4(curve.from.y, curve.control1.y, curve.control2.y, curve.to.y))
        }
    }

    /// Calls `body` with each subpath's curves, and whether it is closed.
    /// With `closing`, as filling does, an open subpath gets a closing line.
    /// Points (zero-length curves) are left out.
    static func forEachSubpath(_ path: borrowing some SegmentContainer & ~Copyable, closing: Bool, _ body: ([BezierCurve], Bool) -> Void) {
        let segments = path.segments
        var curves: [BezierCurve] = []
        curves.reserveCapacity(segments.count + 1)
        var current = Point.zero
        var start = Point.zero
        func add(_ curve: BezierCurve) {
            if !curve.isPoint { curves.append(curve) }
        }
        func finish(closed: Bool) {
            if closing && !closed && current != start { add(BezierCurve(from: current, to: start)) }
            if !curves.isEmpty { body(curves, closed || closing) }
            curves.removeAll(keepingCapacity: true)
        }
        for index in segments.indices {
            switch segments[index] {
            case let .move(to: p):
                finish(closed: false)
                current = p
                start = p
            case let .line(to: p):
                add(BezierCurve(from: current, to: p))
                current = p
            case let .quadCurve(to: p, control: c):
                add(BezierCurve(from: current, control: c, to: p))
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                add(BezierCurve(from: current, control1: c1, control2: c2, to: p))
                current = p
            case .close:
                if current != start { add(BezierCurve(from: current, to: start)) }
                current = start
                finish(closed: true)
            }
        }
        finish(closed: false)
    }

    static func appendLoop(_ curves: [BezierCurve], to path: inout BezierPath) {
        guard let first = curves.first else { return }
        path.move(to: first.from)
        for (index, curve) in curves.enumerated() {
            // Z draws the final line back to the start.
            if index == curves.count - 1 && curve.order == .line && curve.to == first.from { break }
            path.append(curve.segment)
        }
        path.close()
    }

    /// Where a curve crosses a line x = value (or y = value), strictly
    /// inside, in order.
    @inline(__always)
    static func crossings(_ curve: BezierCurve, isX: Bool, value: Double, into roots: inout Roots) {
        let p0 = isX ? curve.from.x : curve.from.y
        let p3 = isX ? curve.to.x : curve.to.y
        if curve.order == .line {
            guard (p0 - value) * (p3 - value) < 0 else { return }
            roots.appendIfUnit((value - p0) / (p3 - p0))
            return
        }
        let p1 = isX ? curve.control1.x : curve.control1.y
        let p2 = isX ? curve.control2.x : curve.control2.y
        let found = Polynomial.cubicRoots(-p0 + 3 * p1 - 3 * p2 + p3, 3 * p0 - 6 * p1 + 3 * p2, 3 * (p1 - p0), p0 - value)
        // In order: the closed form gives them in any.
        var t = (found.count > 0 ? found[0] : 2, found.count > 1 ? found[1] : 2, found.count > 2 ? found[2] : 2)
        if t.0 > t.1 { swap(&t.0, &t.1) }
        if t.1 > t.2 { swap(&t.1, &t.2) }
        if t.0 > t.1 { swap(&t.0, &t.1) }
        if t.0 > 1e-12 && t.0 < 1 - 1e-12 { roots.appendIfUnit(t.0) }
        if t.1 > 1e-12 && t.1 < 1 - 1e-12 { roots.appendIfUnit(t.1) }
        if t.2 > 1e-12 && t.2 < 1 - 1e-12 { roots.appendIfUnit(t.2) }
    }

    /// The part of a curve between two parameters, with ends at a crossing
    /// moved exactly onto the side's line.
    @inline(__always)
    static func piece(_ curve: BezierCurve, _ t0: Double, _ t1: Double, side: Side) -> BezierCurve {
        if t0 == 0 && t1 == 1 { return curve }
        let part = curve.split(from: t0, to: t1)
        let from = t0 > 0 ? side.snapped(part.from) : part.from
        let to = t1 < 1 ? side.snapped(part.to) : part.to
        if curve.order == .line { return BezierCurve(from: from, to: to) }
        return BezierCurve(order: curve.order, from: from, control1: part.control1, control2: part.control2, to: to)
    }

    /// One Sutherland–Hodgman pass: the loop's part inside `side`, with
    /// lines along the side where it went outside.
    static func clip(_ loop: [BezierCurve], to side: Side, into out: inout [BezierCurve]) {
        out.removeAll(keepingCapacity: true)
        // Nil until the first piece says which side the loop starts on.
        var outside: Bool? = nil
        var exit: Point? = nil
        var lastIsBridge = false

        func bridge(_ a: Point, _ b: Point) {
            guard a != b else { return }
            if lastIsBridge, let last = out.last {
                // Extend the bridge before rather than start another.
                out.removeLast()
                lastIsBridge = false
                if last.from != b {
                    out.append(BezierCurve(from: last.from, to: b))
                    lastIsBridge = true
                }
                return
            }
            out.append(BezierCurve(from: a, to: b))
            lastIsBridge = true
        }
        func keep(_ curve: BezierCurve) {
            if outside == true, let exit { bridge(exit, curve.from) }
            exit = nil
            outside = false
            out.append(curve)
            lastIsBridge = false
        }
        func drop(_ curve: BezierCurve) {
            if outside == false { exit = curve.from }
            outside = true
        }

        for curve in loop {
            let s0 = side.signed(curve.from)
            let s1 = side.signed(curve.control1)
            let s2 = side.signed(curve.control2)
            let s3 = side.signed(curve.to)
            if min4(s0, s1, s2, s3) >= 0 {
                keep(curve)
                continue
            }
            if max4(s0, s1, s2, s3) <= 0 {
                drop(curve)
                continue
            }
            var roots = Roots()
            crossings(curve, isX: side.isX, value: side.value, into: &roots)
            var t0 = 0.0
            for k in 0...roots.count {
                let t1 = k < roots.count ? roots[k] : 1.0
                guard t1 > t0 else { continue }
                let part = piece(curve, t0, t1, side: side)
                if side.signed(curve.point(at: (t0 + t1) / 2)) >= 0 { keep(part) } else { drop(part) }
                t0 = t1
            }
        }
        // Ending outside: bridge back to where the loop first came in.
        if outside == true, let exit, let first = out.first {
            bridge(exit, first.from)
            // The closing bridge may continue the opening one.
            if out.count > 2, lastIsBridge, let last = out.last, out[0].order == .line,
               side.signed(out[0].from) == 0, side.signed(out[0].to) == 0, last.to == out[0].from {
                out[0] = BezierCurve(from: last.from, to: out[0].to)
                out.removeLast()
                if out[0].from == out[0].to { out.removeFirst() }
            }
        }
    }

    /// A line crossing the rectangle's edge, split where it enters and
    /// leaves (Liang–Barsky), with the cut points exactly on the sides.
    @inline(__always)
    fileprivate static func forEachPiece(ofLine line: BezierCurve, inside rect: Rect, _ body: (BezierCurve, Bool) -> Void) {
        let a = line.from
        let d = line.to - line.from
        var t0 = 0.0
        var t1 = 1.0
        // The side that set each end: 0 none, 1 x = min, 2 x = max,
        // 3 y = min, 4 y = max.
        var side0 = 0
        var side1 = 0
        func clip(_ p: Double, _ q: Double, _ side: Int) -> Bool {
            if p == 0 { return q >= 0 }
            let r = q / p
            if p < 0 {
                if r > t1 { return false }
                if r > t0 { t0 = r; side0 = side }
            } else {
                if r < t0 { return false }
                if r < t1 { t1 = r; side1 = side }
            }
            return true
        }
        guard clip(-d.x, a.x - rect.min.x, 1), clip(d.x, rect.max.x - a.x, 2),
              clip(-d.y, a.y - rect.min.y, 3), clip(d.y, rect.max.y - a.y, 4),
              t1 - t0 > 1e-12 else {
            body(line, false)
            return
        }
        func point(_ t: Double, _ side: Int) -> Point {
            var p = a + d * t
            switch side {
            case 1: p.x = rect.min.x
            case 2: p.x = rect.max.x
            case 3: p.y = rect.min.y
            case 4: p.y = rect.max.y
            default: break
            }
            // Rounding may leave the other coordinate a hair outside.
            p.x = min(max(p.x, rect.min.x), rect.max.x)
            p.y = min(max(p.y, rect.min.y), rect.max.y)
            return p
        }
        let enter = t0 > 1e-12 ? point(t0, side0) : line.from
        let leave = t1 < 1 - 1e-12 ? point(t1, side1) : line.to
        if t0 > 1e-12 { body(BezierCurve(from: line.from, to: enter), false) }
        body(BezierCurve(from: enter, to: leave), true)
        if t1 < 1 - 1e-12 { body(BezierCurve(from: leave, to: line.to), false) }
    }

    /// A curve split where it crosses the rectangle's sides, each piece
    /// marked by whether it lies inside.
    static func appendPieces(of curve: BezierCurve, inside rect: Rect, to run: inout [(curve: BezierCurve, kept: Bool)]) {
        forEachPiece(of: curve, inside: rect) { piece, kept in run.append((piece, kept)) }
    }

    /// Calls `body` with each piece of a curve split where it crosses the
    /// rectangle's sides, and whether it lies inside.
    @inline(__always)
    static func forEachPiece(of curve: BezierCurve, inside rect: Rect, _ body: (BezierCurve, Bool) -> Void) {
        var box = Bounds()
        box.add(curve)
        if box.minX >= rect.min.x && box.maxX <= rect.max.x && box.minY >= rect.min.y && box.maxY <= rect.max.y {
            body(curve, true)
            return
        }
        if box.maxX < rect.min.x || box.minX > rect.max.x || box.maxY < rect.min.y || box.minY > rect.max.y {
            body(curve, false)
            return
        }
        if curve.order == .line {
            forEachPiece(ofLine: curve, inside: rect, body)
            return
        }
        // At most three crossings of each side, kept in order.
        var cuts = InlineArray<12, Double>(repeating: 0)
        var count = 0
        for side in 0..<4 {
            var roots = Roots()
            switch side {
            case 0: crossings(curve, isX: true, value: rect.min.x, into: &roots)
            case 1: crossings(curve, isX: true, value: rect.max.x, into: &roots)
            case 2: crossings(curve, isX: false, value: rect.min.y, into: &roots)
            default: crossings(curve, isX: false, value: rect.max.y, into: &roots)
            }
            for k in 0..<roots.count {
                var i = count
                while i > 0 && cuts[i - 1] > roots[k] {
                    cuts[i] = cuts[i - 1]
                    i -= 1
                }
                cuts[i] = roots[k]
                count += 1
            }
        }
        var t0 = 0.0
        for k in 0...count {
            let t1 = k < count ? cuts[k] : 1.0
            guard t1 - t0 > 1e-12 else { continue }
            let part = t0 == 0 && t1 == 1 ? curve : curve.split(from: t0, to: t1)
            body(part, rect.contains(point: curve.point(at: (t0 + t1) / 2)))
            t0 = t1
        }
    }
}
