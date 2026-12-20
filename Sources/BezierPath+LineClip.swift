//
//  BezierPath+LineClip.swift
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

//  Clipping a path's lines and curves (not its fill) to another path's
//  fill, as Clipper2 clips open paths and CGPath's lineIntersection does.
//
//  1. Each of this path's curves is cut where it crosses or touches the
//     clip's outline, found with the same broad and narrow phases as
//     intersections.
//  2. Each piece is inside or outside the clip's fill all along, so one
//     winding test at its middle decides it. A piece that follows on from
//     the one before without touching the outline in between inherits its
//     answer, so stretches far from the outline cost nothing.
//  3. Kept pieces are joined into subpaths in their original order. A
//     closed subpath kept whole stays closed; one cut open starts after a
//     cut, so its kept stretch across the start is one subpath.

public extension SegmentContainer where Self: ~Copyable {

    /// The parts of this path's lines and curves inside `clip`'s fill, as
    /// open subpaths (a closed subpath wholly inside stays closed).
    func lineIntersection(_ clip: borrowing some SegmentContainer & ~Copyable, fillRule: BezierPath.FillRule = .nonZero) -> BezierPath {
        LineClip.run(self, clip, fillRule: fillRule, inside: true)
    }

    /// The parts of this path's lines and curves outside `clip`'s fill.
    func lineSubtracting(_ clip: borrowing some SegmentContainer & ~Copyable, fillRule: BezierPath.FillRule = .nonZero) -> BezierPath {
        LineClip.run(self, clip, fillRule: fillRule, inside: false)
    }
}

enum LineClip {

    static func run(
        _ path: borrowing some SegmentContainer & ~Copyable, _ clip: borrowing some SegmentContainer & ~Copyable, fillRule: BezierPath.FillRule, inside: Bool
    ) -> BezierPath {
        let subject = CurveTable(path)
        guard !subject.entries.isEmpty else { return BezierPath() }
        var region = CurveTable()
        region.append(clip, operand: 0, closingOpenSubpaths: true)
        guard !region.entries.isEmpty else { return inside ? BezierPath() : copy(subject) }

        let cuts = cuts(subject, region)
        let index = WindingIndex(region)

        // Every piece, in path order, with whether it's kept.
        var result = BezierPath()
        var run: [(curve: BezierCurve, kept: Bool)] = []
        var previousInside: Bool? = nil
        var subpathFirst = 0
        for k in subject.entries.indices {
            let entry = subject.entries[k]
            if k > 0 && subject.entries[k - 1].next != k {
                emit(run, closed: subject.entries[k - 1].next == subpathFirst, into: &result)
                run.removeAll(keepingCapacity: true)
                previousInside = nil
                subpathFirst = k
            }
            let curveCuts = cuts[k]
            var start = 0.0
            // The cuts inside the curve, then its end.
            for c in 0...curveCuts.interior.count {
                let end = c < curveCuts.interior.count ? curveCuts.interior[c] : 1.0
                let touchesBefore = c > 0 || curveCuts.atStart
                var isInside: Bool
                if !touchesBefore, let previousInside {
                    isInside = previousInside
                } else {
                    let middle = entry.curve.point(at: (start + end) / 2)
                    isInside = fillRule.isInside(index.windings(at: middle).0)
                }
                let piece = start == 0 && end == 1 ? entry.curve : entry.curve.split(from: start, to: end)
                run.append((piece, isInside == inside))
                previousInside = curveCuts.atEnd ? nil : isInside
                start = end
            }
        }
        let last = subject.entries.count - 1
        emit(run, closed: subject.entries[last].next == subpathFirst && last >= subpathFirst, into: &result)
        return result
    }

    /// Where each curve meets the clip's outline: parameters strictly
    /// inside, sorted with near-duplicates merged, and whether it meets at
    /// either end.
    struct Cuts {
        var interior: [Double] = []
        var atStart = false
        var atEnd = false
    }

    static func cuts(_ subject: CurveTable, _ region: CurveTable) -> [Cuts] {
        var all = [Cuts](repeating: Cuts(), count: subject.entries.count)
        var boxes: [CurveTable.Box] = []
        boxes.reserveCapacity(subject.entries.count + region.entries.count)
        for entry in subject.entries { boxes.append(entry.box) }
        for entry in region.entries { boxes.append(entry.box) }
        let split = subject.entries.count
        var hits = IntersectionHits()
        let ends = 1e-9
        BoxPairs.forEach(boxes, split: split) { i, j in
            hits.removeAll()
            subject.intersect(i, with: j - split, of: region, into: &hits)
            for h in 0..<hits.count {
                let t = hits[h].t1
                if t <= ends {
                    all[i].atStart = true
                } else if t >= 1 - ends {
                    all[i].atEnd = true
                } else {
                    all[i].interior.append(t)
                }
            }
        }
        for k in all.indices where all[k].interior.count > 1 {
            all[k].interior.sort()
            var merged: [Double] = []
            merged.reserveCapacity(all[k].interior.count)
            for t in all[k].interior where merged.last.map({ t - $0 > ends }) ?? true {
                merged.append(t)
            }
            all[k].interior = merged
        }
        return all
    }

    /// Adds one subpath's kept pieces as subpaths of their own.
    static func emit(_ run: [(curve: BezierCurve, kept: Bool)], closed: Bool, into path: inout BezierPath) {
        guard !run.isEmpty else { return }
        var firstDropped = -1
        for k in run.indices where !run[k].kept {
            firstDropped = k
            break
        }
        if firstDropped < 0 {
            // Kept whole.
            path.move(to: run[0].curve.from)
            for piece in run { path.append(piece.curve.segment) }
            if closed { path.close() }
            return
        }
        // A closed subpath starts after a dropped piece, so a stretch kept
        // across its start stays one subpath.
        let start = closed ? firstDropped : 0
        var open = false
        for step in 0..<run.count {
            let piece = run[(start + step) % run.count]
            if !piece.kept {
                open = false
                continue
            }
            if !open {
                path.move(to: piece.curve.from)
                open = true
            }
            path.append(piece.curve.segment)
        }
    }

    /// The subject's curves unchanged, as open or closed subpaths.
    fileprivate static func copy(_ subject: CurveTable) -> BezierPath {
        var result = BezierPath()
        var run: [(curve: BezierCurve, kept: Bool)] = []
        var subpathFirst = 0
        for k in subject.entries.indices {
            if k > 0 && subject.entries[k - 1].next != k {
                emit(run, closed: subject.entries[k - 1].next == subpathFirst, into: &result)
                run.removeAll(keepingCapacity: true)
                subpathFirst = k
            }
            run.append((subject.entries[k].curve, true))
        }
        emit(run, closed: subject.entries[subject.entries.count - 1].next == subpathFirst, into: &result)
        return result
    }
}
