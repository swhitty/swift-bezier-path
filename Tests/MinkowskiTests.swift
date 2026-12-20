//
//  MinkowskiTests.swift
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

//  Minkowski sums checked point by point: q is in path ⊕ P exactly when
//  the pattern reflected and moved to q, q − P, meets the path, by
//  crossing one of its curves or holding one of its subpaths whole. Point
//  reduction checked by distances both ways.

@testable import BezierPath
import Testing

struct MinkowskiTests {

    enum Pattern: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case square
        case triangle
        case ell

        var testDescription: String { rawValue }

        /// Vertices around the origin; the triangle and the L sit off it, so
        /// sum and difference differ.
        var points: [Point] {
            switch self {
            case .square: [Point(-6, -6), Point(6, -6), Point(6, 6), Point(-6, 6)]
            case .triangle: [Point(2, 1), Point(16, 4), Point(5, 13)]
            case .ell: [Point(-4, -4), Point(10, -4), Point(10, 1), Point(1, 1), Point(1, 12), Point(-4, 12)]
            }
        }

        func path(scaled scale: Double = 1, at offset: Point = .zero) -> BezierPath {
            var path = BezierPath()
            path.move(to: points[0] * scale + offset)
            for p in points.dropFirst() { path.line(to: p * scale + offset) }
            path.close()
            return path
        }
    }

    /// Whether the region meets the path's lines and curves.
    private func meets(_ region: borrowing BezierPath, _ path: borrowing BezierPath) -> Bool {
        if !path.intersections(with: region).isEmpty { return true }
        var starts: [Point] = []
        path.forEachCurve { _, curve in starts.append(curve.from) }
        return starts.contains { region.contains($0) }
    }

    private func probes(_ result: borrowing BezierPath, count: Int, seed: UInt64) -> [Point] {
        guard let box = result.controlBox else { return [] }
        let outline = closedOutline(result)
        var rng = SplitMix64(seed: seed)
        var points: [Point] = []
        while points.count < count {
            let p = Point(
                Double.random(in: (box.min.x - 10)...(box.max.x + 10), using: &rng),
                Double.random(in: (box.min.y - 10)...(box.max.y + 10), using: &rng)
            )
            if let near = outline.project(p), near.distance < 1e-3 { continue }
            points.append(p)
        }
        return points
    }

    @Test(arguments: PathFixture.drawable, Pattern.allCases)
    func sumsMatchSweptPattern(_ fixture: PathFixture, _ pattern: Pattern) {
        let path = fixture.path
        let sum = path.minkowskiSum(pattern.path())
        for q in probes(sum, count: 120, seed: 41) {
            // q − P: the pattern turned half round, at q.
            #expect(sum.contains(q) == meets(pattern.path(scaled: -1, at: q), path), "\(q)")
        }
    }

    @Test(arguments: PathFixture.drawable, Pattern.allCases)
    func differencesMatchSweptPattern(_ fixture: PathFixture, _ pattern: Pattern) {
        let path = fixture.path
        let difference = path.minkowskiDifference(pattern.path())
        for q in probes(difference, count: 120, seed: 43) {
            #expect(difference.contains(q) == meets(pattern.path(at: q), path), "\(q)")
        }
    }

    @Test
    func lineSweptBySquareIsARectangle() {
        var line = BezierPath()
        line.move(to: Point(0, 0))
        line.line(to: Point(100, 0))
        let sum = line.minkowskiSum(Pattern.square.path())
        var area = 0.0
        sum.forEachCurve(closingOpenSubpaths: true) { _, curve in area += curve.signedAreaContribution }
        #expect(abs(area - 112 * 12) < 1e-9)
    }

    @Test(arguments: PathFixture.drawable)
    func gallery(_ fixture: PathFixture) {
        let path = fixture.path
        var svg = SVGDocument("minkowski · \(fixture.name)")
        svg.note("The path (dark) swept by an L (green), and by the L turned half round (orange outline).")
        svg.path(path.minkowskiSum(Pattern.ell.path()), style: .result, anatomy: false)
        svg.path(path.minkowskiDifference(Pattern.ell.path()), style: SVGDocument.Style(stroke: "#d97706", fill: nil, strokeWidth: 1.5), anatomy: false)
        svg.path(path, style: .outline, anatomy: false)
        SVGOutput.write(svg, to: "minkowski/\(fixture.name)")
    }

    // MARK: Point reduction

    /// Points along every curve of a path.
    private func samples(_ path: borrowing BezierPath) -> [Point] {
        var points: [Point] = []
        path.forEachCurve { _, curve in
            for k in 0...16 { points.append(curve.point(at: Double(k) / 16)) }
        }
        return points
    }

    @Test(arguments: PathFixture.drawable, [0.5, 4.0])
    func simplifiedStaysWithinTolerance(_ fixture: PathFixture, _ tolerance: Double) {
        let path = fixture.path
        // Nothing but points: simplified away.
        guard path.length() > 0 else { return }
        let simple = path.simplified(tolerance: tolerance)
        #expect(simple.count <= path.count + 1)
        for p in samples(path) {
            let d = simple.project(p)?.distance ?? .infinity
            #expect(d <= tolerance + 1e-9, "original \(p) is \(d) away")
        }
        for p in samples(simple) {
            let d = path.project(p)?.distance ?? .infinity
            #expect(d <= tolerance + 1e-9, "simplified \(p) is \(d) away")
        }
    }

    @Test
    func noisyLineBecomesOneSegment() {
        var path = BezierPath()
        path.move(to: Point(0, 0))
        var rng = SplitMix64(seed: 5)
        for x in 1..<200 { path.line(to: Point(Double(x), Double.random(in: -0.4...0.4, using: &rng))) }
        path.line(to: Point(200, 0))
        let simple = path.simplified(tolerance: 0.5)
        #expect(simple.count == 2)
    }

    @Test
    func collinearPointsLeaveASquare() {
        var path = BezierPath()
        path.move(to: Point(0, 0))
        for p in [Point(5, 0), Point(10, 0), Point(10, 3), Point(10, 10), Point(4, 10), Point(0, 10), Point(0, 6)] {
            path.line(to: p)
        }
        path.close()
        let simple = path.simplified(tolerance: 0.01)
        // Move, three lines, close.
        #expect(simple.count == 5)
        var area = 0.0
        simple.forEachCurve(closingOpenSubpaths: true) { _, curve in area += curve.signedAreaContribution }
        #expect(abs(abs(area) - 100) < 1e-9)
    }

    @Test
    func curvesStayUnlessFlat() {
        let circle = PathFixture(name: "", data: Shapes.circle(cx: 50, cy: 50, r: 40), kinds: [], notes: "").path
        let simple = circle.simplified(tolerance: 0.5)
        #expect(simple.count == circle.count)
        let flat = PathFixture(name: "", data: "M 0 0 C 30 0.2 60 -0.2 100 0", kinds: [], notes: "").path
        let line = flat.simplified(tolerance: 0.5)
        let segments = line.segments
        var lines = 0
        for k in segments.indices { if case .line = segments[k] { lines += 1 } }
        #expect(lines == 1)
    }
}
