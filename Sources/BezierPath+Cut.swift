//
//  BezierPath+Cut.swift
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

//  The vector editor's cutting tools.
//
//  - Scissors: `cut(at:)` opens a path at chosen locations, and `cut(by:)`
//    wherever another path crosses it. A closed subpath cut once becomes one
//    open subpath starting and ending there.
//  - Knife: `knifed(by:)` splits the filled area along a cutting path into
//    separate pieces. A cut only separates where it crosses all the way;
//    one that stops partway leaves its piece whole.
//  - Join: `joined(tolerance:)` chains open subpaths whose ends meet into
//    longer ones, closing any that come back to their start.

public extension SegmentContainer where Self: ~Copyable {

    /// The path opened at each location: every piece an open subpath.
    /// Locations on a segment's ends cut at that vertex; those at an open
    /// subpath's own ends, naming moves, or outside 0...1 change nothing.
    func cut(at locations: [PathLocation]) -> BezierPath {
        let cuts = locations.filter { $0.t >= 0 && $0.t <= 1 }.sorted()
        var result = BezierPath(capacity: segments.count + 2 * cuts.count)
        var curves: [(index: Int, curve: BezierCurve)] = []
        var k = 0
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            switch segments[i] {
            case let .move(to: p):
                Cut.flush(&curves, closed: false, cuts, &k, into: &result)
                current = p
                start = p
            case let .line(to: p):
                curves.append((i, BezierCurve(from: current, to: p)))
                current = p
            case let .quadCurve(to: p, control: c):
                curves.append((i, BezierCurve(from: current, control: c, to: p)))
                current = p
            case let .curve(to: p, control1: c1, control2: c2):
                curves.append((i, BezierCurve(from: current, control1: c1, control2: c2, to: p)))
                current = p
            case .close:
                if current != start { curves.append((i, BezierCurve(from: current, to: start))) }
                Cut.flush(&curves, closed: true, cuts, &k, into: &result)
                current = start
            }
        }
        Cut.flush(&curves, closed: false, cuts, &k, into: &result)
        return result
    }

    /// The path opened wherever `other` crosses or touches it.
    func cut(by other: borrowing some SegmentContainer & ~Copyable) -> BezierPath {
        let hits = intersections(with: other)
        var locations: [PathLocation] = []
        for hit in hits { locations.append(hit.location1) }
        return cut(at: locations)
    }

    /// The filled area split along `knife` into separate pieces, each a
    /// closed path. Where the knife stops partway across a piece it leaves
    /// it whole; a closed knife cuts out what it encloses.
    func knifed(by knife: borrowing some SegmentContainer & ~Copyable, fillRule: BezierPath.FillRule = .nonZero) -> UniqueArray<BezierPath> {
        var shapes = UniqueArray<BezierPath>(capacity: 2)
        shapes.append(BezierPath(copying: self))
        shapes.append(BezierPath(copying: knife))
        let arrangement = Arrangement(shapes, filled: 1)
        var covered = [Bool](repeating: false, count: arrangement.faceCount)
        for face in 0..<arrangement.faceCount { covered[face] = arrangement.covers(face, 0, fillRule) }
        let (labels, count) = arrangement.pieces(covered)
        var result = UniqueArray<BezierPath>(capacity: segments.count)
        for loops in arrangement.regions(labels, count: count) {
            var path = BezierPath()
            for loop in loops { loop.append(to: &path) }
            result.append(path)
        }
        return result
    }

    /// Open subpaths joined end to end wherever their ends lie within
    /// `tolerance`, reversing them as needed; a chain that comes back to
    /// its start is closed. Where several ends meet at one point, the
    /// nearest pair joins first. Closed subpaths are kept as they are.
    func joined(tolerance: Double = 1e-9) -> BezierPath {
        var opens: [[BezierCurve]] = []
        var result = BezierPath(capacity: segments.count)
        var curves: [BezierCurve] = []
        var closedSegments: [BezierPath.Segment] = []
        let segments = self.segments
        var current = Point.zero
        var start = Point.zero
        for i in 0..<segments.count {
            let segment = segments[i]
            switch segment {
            case let .move(to: p):
                if !curves.isEmpty { opens.append(curves) }
                curves.removeAll()
                current = p
                start = p
            case .close:
                if !curves.isEmpty {
                    closedSegments.append(.move(to: start))
                    for curve in curves { closedSegments.append(curve.segment) }
                    closedSegments.append(.close)
                }
                curves.removeAll()
                current = start
            default:
                let curve: BezierCurve
                switch segment {
                case let .line(to: p): curve = BezierCurve(from: current, to: p)
                case let .quadCurve(to: p, control: c): curve = BezierCurve(from: current, control: c, to: p)
                case let .curve(to: p, control1: c1, control2: c2): curve = BezierCurve(from: current, control1: c1, control2: c2, to: p)
                default: preconditionFailure()
                }
                curves.append(curve)
                current = curve.to
            }
        }
        if !curves.isEmpty { opens.append(curves) }
        for segment in closedSegments { result.append(segment) }
        Join.chain(opens, tolerance: max(tolerance, 0), into: &result)
        return result
    }
}

enum Cut {

    /// Writes one subpath's pieces, cut at the locations naming its
    /// segments, and empties `curves`.
    static func flush(
        _ curves: inout [(index: Int, curve: BezierCurve)], closed: Bool,
        _ cuts: [PathLocation], _ k: inout Int, into path: inout BezierPath
    ) {
        defer { curves.removeAll(keepingCapacity: true) }
        guard let last = curves.last?.index else { return }
        // Positions along the subpath: ordinal + t.
        var positions: [Double] = []
        var ordinal = 0
        while k < cuts.count && cuts[k].segmentIndex <= last {
            let cut = cuts[k]
            k += 1
            while ordinal < curves.count && curves[ordinal].index < cut.segmentIndex { ordinal += 1 }
            guard ordinal < curves.count && curves[ordinal].index == cut.segmentIndex else { continue }
            positions.append(Double(ordinal) + cut.t)
        }
        let n = Double(curves.count)
        if closed {
            positions = positions.map { $0 >= n ? $0 - n : $0 }
        } else {
            positions.removeAll { $0 <= 0 || $0 >= n }
        }
        positions.sort()
        var unique: [Double] = []
        for u in positions where unique.last != u { unique.append(u) }

        if unique.isEmpty {
            path.move(to: curves[0].curve.from)
            for (_, curve) in curves { path.append(curve.segment) }
            if closed { path.close() }
            return
        }
        if closed {
            for j in unique.indices {
                let u1 = j + 1 < unique.count ? unique[j + 1] : unique[0] + n
                piece(curves, from: unique[j], to: u1, into: &path)
            }
        } else {
            let bounds = [0] + unique + [n]
            for j in 0..<(bounds.count - 1) {
                piece(curves, from: bounds[j], to: bounds[j + 1], into: &path)
            }
        }
    }

    /// The part of a subpath between two positions, wrapping past its end.
    fileprivate static func piece(_ curves: [(index: Int, curve: BezierCurve)], from u0: Double, to u1: Double, into path: inout BezierPath) {
        let n = curves.count
        var u = u0
        var started = false
        while u < u1 {
            let ordinal = Int(u.rounded(.down))
            let curve = curves[ordinal % n].curve
            let t0 = u - Double(ordinal)
            let t1 = min(u1 - Double(ordinal), 1)
            if !started {
                path.move(to: t0 == 0 ? curve.from : curve.point(at: t0))
                started = true
            }
            if t1 > t0 {
                let part = (t0 == 0 && t1 == 1) ? curve : curve.split(from: t0, to: t1)
                let end = t1 == 1 ? curve.to : curve.point(at: t1)
                path.append(segment(part, to: end))
            }
            u = Double(ordinal) + 1
        }
    }

    /// The segment drawing `curve`, ending exactly at `end`.
    static func segment(_ curve: BezierCurve, to end: Point) -> BezierPath.Segment {
        switch curve.order {
        case .line: .line(to: end)
        case .quadratic: .quadCurve(to: end, control: curve.quadraticControl)
        case .cubic: .curve(to: end, control1: curve.control1, control2: curve.control2)
        }
    }
}

enum Join {

    /// Chains open curve runs end to end and appends them.
    static func chain(_ runs: [[BezierCurve]], tolerance: Double, into path: inout BezierPath) {
        guard !runs.isEmpty else { return }
        // Ends: 2r is run r's start, 2r + 1 its end. Found through a grid of
        // cells as wide as the tolerance.
        var scale = 0.0
        for run in runs {
            for curve in run { scale = max(scale, curve.controlScale) }
        }
        // Cells wider than the tolerance, so most searches stay in one.
        let cell = max(16 * tolerance, scale * 1e-12, 1e-300)
        func point(_ end: Int) -> Point { end & 1 == 0 ? runs[end >> 1][0].from : runs[end >> 1][runs[end >> 1].count - 1].to }
        struct Key: Comparable {
            var x: Int64
            var y: Int64
            static func < (a: Key, b: Key) -> Bool { a.x != b.x ? a.x < b.x : a.y < b.y }
        }
        func key(_ p: Point) -> Key {
            Key(x: Int64((p.x / cell).rounded(.down).clamped(-9e15, 9e15)), y: Int64((p.y / cell).rounded(.down).clamped(-9e15, 9e15)))
        }
        // Every end by cell, sorted, found by binary search.
        var grid: [(key: Key, end: Int)] = []
        grid.reserveCapacity(2 * runs.count)
        for end in 0..<(2 * runs.count) { grid.append((key(point(end)), end)) }
        grid.sort { $0.key < $1.key }

        var used = [Bool](repeating: false, count: runs.count)
        /// The nearest free end within tolerance of `end`'s point, not on
        /// run `skip`.
        func partner(_ p: Point, skip: Int) -> Int? {
            let lo = key(Point(x: p.x - tolerance, y: p.y - tolerance))
            let hi = key(Point(x: p.x + tolerance, y: p.y + tolerance))
            var best: Int?
            var bestDistance = Double.infinity
            for x in lo.x...hi.x {
                for y in lo.y...hi.y {
                    let cellKey = Key(x: x, y: y)
                    var lo = 0
                    var hi = grid.count
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if grid[mid].key < cellKey { lo = mid + 1 } else { hi = mid }
                    }
                    while lo < grid.count && grid[lo].key == cellKey {
                        let end = grid[lo].end
                        lo += 1
                        guard !used[end >> 1] && end >> 1 != skip else { continue }
                        let d = point(end).distance(to: p)
                        if d <= tolerance && d < bestDistance {
                            best = end
                            bestDistance = d
                        }
                    }
                }
            }
            return best
        }

        var forward: [(run: Int, reversed: Bool)] = []
        var backward: [(run: Int, reversed: Bool)] = []
        var chain: [BezierCurve] = []
        for first in runs.indices where !used[first] {
            used[first] = true
            forward.removeAll(keepingCapacity: true)
            backward.removeAll(keepingCapacity: true)
            forward.append((first, false))
            // Forward from the end, then backward from the start.
            var tail = runs[first][runs[first].count - 1].to
            while let end = partner(tail, skip: first) {
                used[end >> 1] = true
                let reversed = end & 1 == 1
                forward.append((end >> 1, reversed))
                tail = reversed ? runs[end >> 1][0].from : runs[end >> 1][runs[end >> 1].count - 1].to
            }
            var head = runs[first][0].from
            while let end = partner(head, skip: first) {
                used[end >> 1] = true
                let reversed = end & 1 == 0
                backward.append((end >> 1, reversed))
                head = reversed ? runs[end >> 1][runs[end >> 1].count - 1].to : runs[end >> 1][0].from
            }

            chain.removeAll(keepingCapacity: true)
            for piece in backward.reversed() + forward {
                let run = runs[piece.run]
                for k in run.indices {
                    var curve = piece.reversed ? run[run.count - 1 - k].reversed() : run[k]
                    if k == 0, let last = chain.last {
                        // Moved onto the chain's end.
                        curve = BezierCurve(order: curve.order, from: last.to, control1: curve.control1, control2: curve.control2, to: curve.to)
                    }
                    chain.append(curve)
                }
            }
            path.move(to: chain[0].from)
            let closes = chain[chain.count - 1].to.distance(to: chain[0].from) <= tolerance && (chain.count > 1 || chain[0].order != .line)
            for (j, curve) in chain.enumerated() {
                let end = closes && j == chain.count - 1 ? chain[0].from : curve.to
                path.append(Cut.segment(curve, to: end))
            }
            if closes { path.close() }
        }
    }
}

private extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}
