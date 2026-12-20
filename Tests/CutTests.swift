//
//  CutTests.swift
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

//  Scissors, knife and join. Cut pieces must add up to the whole and end at
//  the cuts; joining shuffled, reversed pieces must give the subpath back;
//  knife pieces must cover the fill exactly once and never straddle the
//  knife.

@testable import BezierPath
import Testing

struct CutTests {

    private func path(_ data: String) -> BezierPath {
        PathFixture(name: "", data: data, kinds: [], notes: "").path
    }

    private func area(_ path: borrowing BezierPath) -> Double {
        var area = 0.0
        path.forEachCurve(closingOpenSubpaths: true) { _, curve in area += curve.signedAreaContribution }
        return area
    }

    private func ends(_ path: borrowing BezierPath) -> [Point] {
        var points: [Point] = []
        let subpaths = path.subpaths
        for k in 0..<subpaths.count {
            var first: Point?
            var last = Point.zero
            subpaths[k].forEachCurve { _, curve in
                if first == nil { first = curve.from }
                last = curve.to
            }
            if let first { points += [first, last] }
        }
        return points
    }

    /// A cut at 0.37 along every drawing segment, and at the end of every
    /// third one.
    private func locations(_ path: borrowing BezierPath) -> [PathLocation] {
        var locations: [PathLocation] = []
        path.forEachCurve { index, _ in
            locations.append(PathLocation(segmentIndex: index, t: 0.37))
            if index % 3 == 0 { locations.append(PathLocation(segmentIndex: index, t: 1)) }
        }
        return locations
    }

    @Test(arguments: PathFixture.drawable)
    func cutPiecesAddUpToTheWhole(_ fixture: PathFixture) {
        let path = fixture.path
        let cuts = locations(path)
        let pieces = path.cut(at: cuts)
        let whole = path.length()
        #expect(abs(pieces.length() - whole) <= 1e-9 * max(whole, 1), "\(pieces.length()) vs \(whole)")
        let pieceEnds = ends(pieces)
        for location in cuts {
            let p = path.point(at: location)
            let d = pieceEnds.map { $0.distance(to: p) }.min() ?? .infinity
            #expect(d <= 1e-9 * max(whole, 1), "no piece ends at \(location)")
        }
        // Nothing is closed after cutting every segment.
        let segments = pieces.segments
        #expect(!segments.indices.contains { segments[$0] == .close })
    }

    @Test(arguments: 0..<20)
    func joinUndoesCut(_ seed: Int) {
        var rng = SplitMix64(seed: UInt64(seed))
        let shapes = [
            Shapes.circle(cx: 100, cy: 100, r: 60),
            Shapes.star(cx: 100, cy: 100, r: 80, points: 7, step: 3),
            "M 10 10 C 60 -20 90 80 150 20 Q 190 0 170 90 L 120 160",
        ]
        let original = path(shapes[seed % shapes.count])
        let closed = original.segments.indices.contains { original.segments[$0] == .close }
        var cuts: [PathLocation] = []
        original.forEachCurve { index, _ in
            for _ in 0..<Int.random(in: 0...2, using: &rng) {
                cuts.append(PathLocation(segmentIndex: index, t: Double.random(in: 0...1, using: &rng)))
            }
        }
        let pieces = original.cut(at: cuts).subpaths
        var order = Array(0..<pieces.count)
        order.shuffle(using: &rng)
        var shuffled = BezierPath()
        for k in order {
            let piece = Bool.random(using: &rng) ? pieces[k].reversed() : pieces[k].copy()
            for segment in piece { shuffled.append(segment) }
        }
        let joined = shuffled.joined(tolerance: 1e-9)
        #expect(joined.subpaths.count == 1)
        let segments = joined.segments
        #expect(segments.indices.contains { segments[$0] == .close } == closed)
        #expect(abs(joined.length() - original.length()) <= 1e-9 * original.length())
        if closed {
            #expect(abs(abs(area(joined)) - abs(area(original))) <= 1e-9 * abs(area(original)))
        }
    }

    @Test
    func joinCloses() {
        let open = path("M 0 0 L 100 0 L 100 100 L 0.0000001 0")
        let joined = open.joined(tolerance: 1e-3)
        let segments = joined.segments
        #expect(segments[segments.count - 1] == .close)
        #expect(segments[segments.count - 2] == .line(to: Point(0, 0)))
        // Beyond the tolerance it stays open.
        let far = path("M 0 0 L 100 0 L 100 100 L 1 0").joined(tolerance: 1e-3)
        #expect(!far.segments.indices.contains { far.segments[$0] == .close })
    }

    @Test
    func cutByLine() {
        let circle = path(Shapes.circle(cx: 100, cy: 100, r: 50))
        let pieces = circle.cut(by: path("M 0 100 L 200 100"))
        let subpaths = pieces.subpaths
        #expect(subpaths.count == 2)
        for p in ends(pieces) {
            #expect(abs(p.y - 100) < 1e-9)
        }
    }

    // MARK: Knife

    private func probes(_ path: borrowing BezierPath, count: Int, seed: UInt64) -> [Point] {
        guard let box = path.controlBox else { return [] }
        var rng = SplitMix64(seed: seed)
        var points: [Point] = []
        let outline = closedOutline(path)
        while points.count < count {
            let p = Point(Double.random(in: (box.min.x - 5)...(box.max.x + 5), using: &rng),
                          Double.random(in: (box.min.y - 5)...(box.max.y + 5), using: &rng))
            if (outline.project(p)?.distance ?? .infinity) < 1e-3 { continue }
            points.append(p)
        }
        return points
    }

    @Test(arguments: PathFixture.drawable)
    func knifePiecesStayOnOneSide(_ fixture: PathFixture) {
        let path = fixture.path
        guard let box = path.controlBox else { return }
        let y = (box.min.y * 0.4 + box.max.y * 0.6)
        let knife = self.path("M \(box.min.x - 10) \(y) L \(box.max.x + 10) \(y)")
        let pieces = path.knifed(by: knife)
        let scale = max(box.max.x - box.min.x, box.max.y - box.min.y, 1)
        for k in 0..<pieces.count {
            let bounds = pieces[k].bounds
            #expect(bounds.max.y <= y + 1e-7 * scale || bounds.min.y >= y - 1e-7 * scale, "piece \(k) straddles y = \(y): \(bounds)")
        }
        for p in probes(path, count: 200, seed: 5) where abs(p.y - y) > 1e-3 {
            let inside = (0..<pieces.count).filter { pieces[$0].contains(p) }
            #expect(inside.count == (path.contains(p) ? 1 : 0), "\(p) in pieces \(inside)")
        }
    }

    @Test
    func knifeCounts() {
        let rect = path(Shapes.rect(x: 0, y: 0, width: 100, height: 100))
        // Straight across: two.
        #expect(rect.knifed(by: path("M -10 50 L 110 50")).count == 2)
        // Stopping inside: whole.
        #expect(rect.knifed(by: path("M -10 50 L 50 50")).count == 1)
        // Zigzag across three times, then clipping a corner: five.
        #expect(rect.knifed(by: path("M -10 -10 L 30 110 L 60 -10 L 90 110 L 120 50")).count == 5)
        // A closed knife inside: the ring and the disk.
        let ring = rect.knifed(by: path(Shapes.circle(cx: 50, cy: 50, r: 20)))
        #expect(ring.count == 2)
        // Missing entirely: whole.
        #expect(rect.knifed(by: path("M 200 0 L 300 100")).count == 1)
        // Along an edge: whole.
        #expect(rect.knifed(by: path("M 0 -10 L 0 110")).count == 1)
    }

    @Test
    func gallery() {
        let shapes = [
            ("ring", Shapes.circle(cx: 100, cy: 100, r: 80) + " " + Shapes.circle(cx: 100, cy: 100, r: 40, clockwise: false)),
            ("star", Shapes.star(cx: 100, cy: 100, r: 85, points: 5, step: 2)),
        ]
        let knife = "M 0 60 C 60 0 120 200 200 120 M 60 0 L 140 200"
        let colors = ["#2563eb", "#16a34a", "#d97706", "#db2777", "#7c3aed", "#0891b2"]
        for (name, data) in shapes {
            let pieces = path(data).knifed(by: path(knife))
            var svg = SVGDocument("knife · \(name)")
            svg.note("\(pieces.count) pieces, cut along the dashed paths.")
            for k in 0..<pieces.count {
                svg.path(pieces[k], style: SVGDocument.Style(stroke: "#111827", fill: colors[k % colors.count], fillOpacity: 0.45, strokeWidth: 1.5), anatomy: false)
            }
            svg.path(path(knife), style: SVGDocument.Style(stroke: "#dc2626", fill: nil, strokeWidth: 1, dashed: true), anatomy: false)
            SVGOutput.write(svg, to: "cut/knife-\(name)")
        }
    }
}
