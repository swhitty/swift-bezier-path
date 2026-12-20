//
//  BezierPath+Measure.swift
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

//  Distance along a path: where a point a given distance along lies, which
//  way the path heads there, the part between two distances (to draw a path
//  on progressively, as SwiftUI's trim does), and points evenly spaced along
//  it (for text on a path or pattern brushes).
//
//  `PathMeasure` measures each curve once and keeps the running totals, so
//  each query is a binary search and a Newton solve on one curve.

/// A path measured along its length, for repeated queries by distance.
public struct PathMeasure: Sendable {

    struct Entry: Sendable {
        var arc: ArcLength
        /// The path segment that draws the curve.
        var segmentIndex: Int
        /// The distance along the path where the curve starts.
        var start: Double
        var subpath: Int
    }

    /// A point along the path.
    public struct Sample: Hashable, Sendable {
        public var distance: Double
        public var location: PathLocation
        public var point: Point
        /// The unit direction of travel.
        public var tangent: Point
    }

    private var entries: [Entry] = []
    /// Per subpath: whether it ends with Z, and its first entry.
    private var subpathClosed: [Bool] = []
    private var subpathFirst: [Int] = []

    /// The length of every drawing segment together.
    public private(set) var length = 0.0

    public init(_ path: borrowing some SegmentContainer & ~Copyable) {
        let segments = path.segments
        var current = Point.zero
        var start = Point.zero
        var subpath = -1
        var open = false
        func add(_ curve: BezierCurve, _ index: Int, into measure: inout PathMeasure) {
            if !open {
                subpath += 1
                measure.subpathClosed.append(false)
                measure.subpathFirst.append(measure.entries.count)
                open = true
            }
            guard !curve.isPoint else { return }
            let arc = ArcLength(curve)
            measure.entries.append(Entry(arc: arc, segmentIndex: index, start: measure.length, subpath: subpath))
            measure.length += arc.total
        }
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                current = p
                start = p
                open = false
            case let .line(to: p):
                add(BezierCurve(from: current, to: p), i, into: &self)
                current = p
            case let .quadCurve(to: p, control: c):
                add(BezierCurve(from: current, control: c, to: p), i, into: &self)
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                add(BezierCurve(from: current, control1: c1, control2: c2, to: p), i, into: &self)
                current = p
            case .close:
                if current != start { add(BezierCurve(from: current, to: start), i, into: &self) }
                if open { subpathClosed[subpath] = true }
                current = start
                open = false
            }
        }
    }

    /// The curve the distance falls on, and the parameter there.
    private func find(_ distance: Double) -> (entry: Int, t: Double)? {
        guard !entries.isEmpty else { return nil }
        let d = min(max(distance, 0), length)
        var lo = 0
        var hi = entries.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if entries[mid].start <= d { lo = mid } else { hi = mid - 1 }
        }
        let entry = entries[lo]
        return (lo, entry.arc.parameter(advancing: d - entry.start, from: 0))
    }

    /// Where on the path `distance` along it lies, clamped to the path.
    public func location(atDistance distance: Double) -> PathLocation? {
        guard let (k, t) = find(distance) else { return nil }
        return PathLocation(segmentIndex: entries[k].segmentIndex, t: t)
    }

    /// The point `distance` along the path, clamped to its ends.
    public func point(atDistance distance: Double) -> Point? {
        guard let (k, t) = find(distance) else { return nil }
        return entries[k].arc.curve.point(at: t)
    }

    /// The direction of travel `distance` along the path.
    public func tangent(atDistance distance: Double) -> Point? {
        guard let (k, t) = find(distance) else { return nil }
        return entries[k].arc.curve.tangent(at: t)
    }

    /// Points `spacing` apart along the path from its start, as far as its
    /// length reaches, walking each curve once.
    public func samples(spacing: Double) -> [Sample] {
        guard spacing > 0, !entries.isEmpty else { return [] }
        var result: [Sample] = []
        result.reserveCapacity(Int(length / spacing) + 1)
        var next = 0.0
        for entry in entries {
            let end = entry.start + entry.arc.total
            var t = 0.0
            var at = entry.start
            while next <= end + 1e-12 * max(length, 1) && next <= length {
                t = entry.arc.parameter(advancing: next - at, from: t)
                at = next
                let curve = entry.arc.curve
                result.append(Sample(
                    distance: next,
                    location: PathLocation(segmentIndex: entry.segmentIndex, t: t),
                    point: curve.point(at: t),
                    tangent: curve.tangent(at: t)
                ))
                next += spacing
            }
        }
        return result
    }

    /// `count` points evenly spaced from the path's start to its end.
    public func samples(count: Int) -> [Sample] {
        guard count > 0 else { return [] }
        guard count > 1 else { return samples(spacing: .infinity) }
        var result = samples(spacing: length / Double(count - 1))
        // Rounding may leave the end one short, or one over.
        if result.count > count { result.removeLast(result.count - count) }
        if result.count < count, let last = entries.last {
            let curve = last.arc.curve
            result.append(Sample(distance: length, location: PathLocation(segmentIndex: last.segmentIndex, t: 1), point: curve.to, tangent: curve.tangent(at: 1)))
        }
        return result
    }

    /// The part of the path between two distances along it. A subpath
    /// taken whole keeps its close; otherwise each part is open.
    public func trimmed(fromDistance from: Double, toDistance to: Double) -> BezierPath {
        var path = BezierPath()
        let a = max(from, 0)
        let b = min(to, length)
        guard b > a, !entries.isEmpty else { return path }
        // The subpath being written, whether every curve of it so far was
        // taken whole, and the last curve taken.
        var subpath = -1
        var whole = false
        var last = -1
        for (k, entry) in entries.enumerated() {
            let start = entry.start
            let end = start + entry.arc.total
            guard end > a && start < b else { continue }
            let t0 = a > start ? entry.arc.parameter(advancing: a - start, from: 0) : 0
            let t1 = b < end ? entry.arc.parameter(advancing: b - start, from: 0) : 1
            let curve = entry.arc.curve
            if entry.subpath != subpath {
                if closes(subpath, whole: whole, last: last) { path.close() }
                subpath = entry.subpath
                whole = subpathFirst[subpath] == k
                path.move(to: t0 == 0 ? curve.from : curve.point(at: t0))
            }
            if t0 != 0 || t1 != 1 { whole = false }
            last = k
            guard t1 > t0 else { continue }
            let part = (t0 == 0 && t1 == 1) ? curve : curve.split(from: t0, to: t1)
            path.append(Cut.segment(part, to: t1 == 1 ? curve.to : curve.point(at: t1)))
        }
        if closes(subpath, whole: whole, last: last) { path.close() }
        return path
    }

    /// Whether a subpath written whole, through its last curve, was closed.
    private func closes(_ subpath: Int, whole: Bool, last: Int) -> Bool {
        subpath >= 0 && whole && subpathClosed[subpath] && last == lastEntry(of: subpath)
    }

    private func lastEntry(of subpath: Int) -> Int {
        var k = subpathFirst[subpath]
        while k + 1 < entries.count && entries[k + 1].subpath == subpath { k += 1 }
        return k
    }
}

public extension SegmentContainer where Self: ~Copyable {

    /// The part of the path between two fractions of its length, 0 its
    /// start and 1 its end, as SwiftUI's `trim(from:to:)` draws it.
    func trimmed(from start: Double, to end: Double) -> BezierPath {
        let measure = PathMeasure(self)
        return measure.trimmed(fromDistance: start * measure.length, toDistance: end * measure.length)
    }

    /// The point `distance` along the path, clamped to its ends. For many
    /// queries, measure the path once with `PathMeasure`.
    func point(atDistance distance: Double) -> Point? {
        PathMeasure(self).point(atDistance: distance)
    }
}
