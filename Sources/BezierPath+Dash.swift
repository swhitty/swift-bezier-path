//
//  BezierPath+Dash.swift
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

//  Dashing: the path cut into the "on" lengths of a repeating pattern, as
//  SVG's stroke-dasharray and CoreGraphics' dashing do. The pattern starts
//  afresh, at `phase`, on each subpath. On a closed subpath a dash running
//  over the start joins the one starting there, so no seam shows.

public extension SegmentContainer where Self: ~Copyable {

    /// The dashes of `pattern`, alternate on and off lengths along the path
    /// starting `phase` into it, each an open subpath. An odd count repeats
    /// to make it even; a pattern without positive length gives the path
    /// back unchanged. Zero-length dashes are kept as points, which round
    /// caps draw as dots.
    ///
    /// `accuracy` bounds the error in each curve's measured length, as a
    /// fraction of its control polygon's length.
    func dashed(pattern: [Double], phase: Double = 0, accuracy: Double = 1e-8) -> BezierPath {
        var lengths = pattern.map { max($0, 0) }
        if lengths.count % 2 == 1 { lengths += lengths }
        var total = 0.0
        for length in lengths { total += length }
        guard total > 0, total.isFinite else { return BezierPath(copying: self) }

        var dasher = Dasher(pattern: lengths, total: total, phase: phase, accuracy: max(accuracy, 1e-12))
        var table = ArcTable()
        let segments = self.segments
        var path = BezierPath(capacity: Dasher.capacity(for: segments, pattern: lengths, total: total))
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                dasher.finish(closed: false, into: &path)
                current = p
                start = p
                dasher.begin(closing: Dasher.closes(segments, after: i))
            case let .line(to: p):
                dasher.add(BezierCurve(from: current, to: p), table: &table, into: &path)
                current = p
            case let .quadCurve(to: p, control: c):
                dasher.add(BezierCurve(from: current, control: c, to: p), table: &table, into: &path)
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                dasher.add(BezierCurve(from: current, control1: c1, control2: c2, to: p), table: &table, into: &path)
                current = p
            case .close:
                if current != start { dasher.add(BezierCurve(from: current, to: start), table: &table, into: &path) }
                dasher.finish(closed: true, into: &path)
                current = start
                dasher.begin(closing: Dasher.closes(segments, after: i))
            }
        }
        dasher.finish(closed: false, into: &path)
        return path
    }
}

/// Walks a subpath's curves through the dash pattern.
struct Dasher {
    let pattern: [Double]
    let total: Double
    let phase: Double
    let accuracy: Double

    /// Where in the pattern the walk is: the entry, and how much of it is
    /// left.
    private var index = 0
    private var left = 0.0
    /// Whether a dash is being drawn: the path's pen is down.
    private var drawing = false
    /// On a closed subpath, the dash that starts at its start, held back
    /// until the end in case the last dash runs on into it.
    private var opening: [BezierPath.Segment] = []
    /// Whether the opening dash is still being drawn.
    private var inOpening = false
    private var started = false
    private var closing = false

    init(pattern: [Double], total: Double, phase: Double, accuracy: Double = 1e-8) {
        self.pattern = pattern
        self.total = total
        self.phase = phase
        self.accuracy = accuracy
    }

    private var isOn: Bool { index % 2 == 0 }

    /// Room for the dashes of `segments`: a move and a segment for each dash
    /// the control polygon, never shorter than the path, would hold, a
    /// segment more for each dash that crosses a joint, and the segments.
    static func capacity(for segments: Span<BezierPath.Segment>, pattern: [Double], total: Double) -> Int {
        var length = 0.0
        var current = Point.zero
        var start = Point.zero
        for segment in segments {
            switch segment {
            case let .move(to: p):
                current = p
                start = p
            case let .line(to: p):
                length += current.distance(to: p)
                current = p
            case let .quadCurve(to: p, control: c):
                length += current.distance(to: c) + c.distance(to: p)
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                length += current.distance(to: c1) + c1.distance(to: c2) + c2.distance(to: p)
                current = p
            case .close:
                length += current.distance(to: start)
                current = start
            }
        }
        let dashes = length / total * Double(pattern.count / 2) + 1
        guard dashes < 1e8 else { return segments.count * 2 }
        return 2 * segments.count + 2 * Int(dashes) + 8
    }

    /// Whether the subpath starting after segment `index` ends with Z.
    static func closes(_ segments: Span<BezierPath.Segment>, after index: Int) -> Bool {
        var j = index + 1
        while j < segments.count {
            switch segments[j] {
            case .move: return false
            case .close: return true
            default: j += 1
            }
        }
        return false
    }

    /// Resets the pattern to `phase` for a new subpath.
    mutating func begin(closing: Bool) {
        self.closing = closing
        var offset = phase.truncatingRemainder(dividingBy: total)
        if offset < 0 { offset += total }
        index = 0
        while offset > 0 && offset >= pattern[index] {
            offset -= pattern[index]
            index = (index + 1) % pattern.count
        }
        left = pattern[index] - offset
        drawing = false
        inOpening = false
        opening.removeAll(keepingCapacity: true)
        started = false
    }

    mutating func add(_ curve: BezierCurve, table: inout ArcTable, into path: inout BezierPath) {
        guard !curve.isPoint else { return }
        if !started {
            started = true
            if isOn {
                drawing = true
                if closing {
                    inOpening = true
                    opening.append(.move(to: curve.from))
                } else {
                    path.move(to: curve.from)
                }
            }
        }
        // Lines need no table: the parameter is the length's fraction.
        if curve.order == .line {
            let length = curve.from.distance(to: curve.to)
            walk(curve, length: length, into: &path) { s in s / length }
        } else {
            // One table, kept in place and refilled for each curve, so
            // neither a lookup nor a curve copies or clears its storage.
            table.measure(curve, accuracy: accuracy)
            walk(curve, length: table.total, into: &path) { s in table.parameter(atLength: s) }
        }
    }

    /// Cuts `curve`, `length` long, at each dash boundary along it, with
    /// `parameter` giving the parameter at a length from its start.
    @inline(__always)
    private mutating func walk(
        _ curve: BezierCurve, length: Double, into path: inout BezierPath, _ parameter: (Double) -> Double
    ) {
        var s = 0.0
        var t = 0.0
        var at = curve.from
        while true {
            // Entries used up here: zero-length dashes become points,
            // zero-length gaps nothing.
            while left <= 0 {
                if isOn && drawing { endDash(at: at, into: &path) }
                index = (index + 1) % pattern.count
                left = pattern[index]
                if isOn { startDash(at: at, into: &path) }
            }
            let remaining = length - s
            if left >= remaining {
                // The rest of the curve lies within this entry.
                if isOn { emit(curve, from: t, to: 1, start: at, end: curve.to, into: &path) }
                left -= remaining
                return
            }
            s += left
            let next = parameter(s)
            let point = curve.point(at: next)
            if isOn {
                emit(curve, from: t, to: next, start: at, end: point, into: &path)
                endDash(at: point, into: &path)
            }
            t = next
            at = point
            index = (index + 1) % pattern.count
            left = pattern[index]
            if isOn { startDash(at: at, into: &path) }
        }
    }

    /// Ends the subpath, writing the opening dash: as its own subpath, or,
    /// on a closed subpath whose last dash is still on, carrying that on.
    mutating func finish(closed: Bool, into path: inout BezierPath) {
        if !opening.isEmpty {
            let joins = closed && drawing && !inOpening
            for segment in joins ? opening.dropFirst() : opening[...] { path.append(segment) }
            if opening.count == 1 && !joins { path.line(to: lastPoint(opening)) }
        }
        opening.removeAll(keepingCapacity: true)
        inOpening = false
        drawing = false
        started = false
    }

    private mutating func startDash(at point: Point, into path: inout BezierPath) {
        drawing = true
        path.move(to: point)
    }

    private mutating func endDash(at point: Point, into path: inout BezierPath) {
        if inOpening {
            inOpening = false
        } else if path.lastIsMove {
            // Nothing drawn: a point.
            path.line(to: point)
        }
        drawing = false
    }

    private mutating func emit(
        _ curve: BezierCurve, from t0: Double, to t1: Double, start: Point, end: Point, into path: inout BezierPath
    ) {
        guard t1 > t0 else { return }
        let part = (t0 == 0 && t1 == 1) ? curve : curve.split(from: t0, to: t1, start: start, end: end)
        let segment = Cut.segment(part, to: end)
        if inOpening {
            opening.append(segment)
        } else {
            path.append(segment)
        }
    }

    private func lastPoint(_ segments: [BezierPath.Segment]) -> Point {
        switch segments[segments.count - 1] {
        case let .move(to: p), let .line(to: p), let .quadCurve(to: p, _), let .curve(to: p, _, _): p
        case .close: .zero
        }
    }
}

extension SegmentContainer where Self: ~Copyable {

    /// Whether the last segment is a move: a dash that has drawn nothing.
    var lastIsMove: Bool {
        guard let last = segments.indices.last else { return false }
        if case .move = segments[last] { return true }
        return false
    }
}
