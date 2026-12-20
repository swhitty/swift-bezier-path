//
//  DecorateTests.swift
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

//  Rounded corners, dashes and variable-width strokes.

@testable import BezierPath
import CoreGraphics
import Foundation
import Testing

struct DecorateTests {

    private func path(_ data: String) -> BezierPath {
        PathFixture(name: "", data: data, kinds: [], notes: "").path
    }

    private func area(_ path: borrowing BezierPath) -> Double {
        var area = 0.0
        path.forEachCurve(closingOpenSubpaths: true) { _, curve in area += curve.signedAreaContribution }
        return area
    }

    private func lengths(_ path: borrowing BezierPath) -> [Double] {
        let subpaths = path.subpaths
        return (0..<subpaths.count).map { subpaths[$0].length() }
    }

    // MARK: Corners

    @Test
    func roundedRectangle() {
        let rect = path("M 0 0 L 100 0 L 100 60 L 0 60 Z")
        let rounded = rect.roundedCorners(radius: 10)
        var lines = 0
        var cubics = 0
        rounded.forEachCurve { _, curve in if curve.order == .line { lines += 1 } else { cubics += 1 } }
        #expect(lines == 4 && cubics == 4)
        let expected = 6000 - (4 - Double.pi) * 100
        // Cubic arcs bulge past the circle by up to 0.027% of the radius.
        #expect(abs(abs(area(rounded)) - expected) < 0.15, "\(abs(area(rounded))) vs \(expected)")
        // Arcs stay on their circles.
        rounded.forEachCurve { _, curve in
            guard curve.order == .cubic else { return }
            let center = Point(x: curve.from.x < 50 ? 10 : 90, y: curve.from.y < 30 || curve.to.y < 30 ? 10 : 50)
            for k in 0...8 {
                let r = curve.point(at: Double(k) / 8).distance(to: center)
                #expect(abs(r - 10) < 0.003, "\(r)")
            }
        }
    }

    @Test
    func radiusIsLimitedByTheSides() {
        let square = path("M 0 0 L 20 0 L 20 20 L 0 20 Z")
        let rounded = square.roundedCorners(radius: 100)
        #expect(abs(abs(area(rounded)) - Double.pi * 100) < 0.2)
    }

    @Test
    func smoothJoinsAndOpenEndsAreKept() {
        let circle = path(Shapes.circle(cx: 50, cy: 50, r: 40))
        let same = circle.roundedCorners(radius: 5) == circle
        #expect(same)
        let open = path("M 0 0 L 50 0 L 50 50")
        let rounded = open.roundedCorners(radius: 5)
        #expect(rounded.segments[0] == .move(to: Point(x: 0, y: 0)))
        #expect(rounded.segments[rounded.count - 1] == .line(to: Point(x: 50, y: 50)))
    }

    @Test(arguments: PathFixture.drawable)
    func roundingStaysNearThePath(_ fixture: PathFixture) {
        let original = fixture.path
        let radius = 6.0
        let rounded = original.roundedCorners(radius: radius)
        rounded.forEachCurve { _, curve in
            for k in 0...4 {
                let p = curve.point(at: Double(k) / 4)
                #expect(p.x.isFinite && p.y.isFinite)
                let d = original.project(p)?.distance ?? .infinity
                #expect(d <= radius + 1e-6, "\(p) is \(d) away")
            }
        }
        #expect(rounded.length() <= original.length() * (1 + 1e-6) + 1e-6)
    }

    // MARK: Dashes

    @Test
    func dashesAlongALine() {
        let line = path("M 0 0 L 100 0")
        let dashes = line.dashed(pattern: [10, 5])
        #expect(lengths(dashes).map { ($0 * 1e9).rounded() / 1e9 } == [10, 10, 10, 10, 10, 10, 10])
        let shifted = line.dashed(pattern: [10, 5], phase: 5)
        let starts = ends(shifted).enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element.x)
        #expect(starts.map { ($0 * 1e9).rounded() / 1e9 } == [0, 10, 25, 40, 55, 70, 85])
    }

    private func ends(_ path: borrowing BezierPath) -> [Point] {
        var points: [Point] = []
        let subpaths = path.subpaths
        for k in 0..<subpaths.count {
            var first: Point?
            var last = Point.zero
            let subpath = subpaths[k].copy()
            let segments = subpath.segments
            for i in segments.indices {
                switch segments[i] {
                case let .move(to: p): first = p; last = p
                case let .line(to: p), let .quadCurve(to: p, _), let .curve(to: p, _, _): last = p
                case .close: break
                }
            }
            if let first { points += [first, last] }
        }
        return points
    }

    @Test
    func closedDashJoinsAcrossTheStart() {
        let square = path("M 0 0 L 40 0 L 40 40 L 0 40 Z")
        let dashes = square.dashed(pattern: [30, 20])
        #expect(lengths(dashes).sorted().map { ($0 * 1e9).rounded() / 1e9 } == [30, 30, 40])
    }

    @Test
    func zeroLengthDashesAreDots() {
        let line = path("M 0 0 L 100 0")
        let dots = line.dashed(pattern: [0, 10])
        // As CoreGraphics: one at the start, none at the very end.
        #expect(dots.subpaths.count == 10)
        #expect(lengths(dots).allSatisfy { $0 == 0 })
    }

    /// The on-length a pattern gives over a subpath of `length`.
    private func expectedOn(_ length: Double, _ pattern: [Double], phase: Double) -> Double {
        let total = pattern.reduce(0, +)
        var offset = phase.truncatingRemainder(dividingBy: total)
        if offset < 0 { offset += total }
        var position = -offset
        var on = 0.0
        var k = 0
        while position < length {
            let end = position + pattern[k]
            if k % 2 == 0 { on += max(0, min(end, length) - max(position, 0)) }
            position = end
            k = (k + 1) % pattern.count
        }
        return on
    }

    @Test(arguments: PathFixture.drawable)
    func dashLengthsAddUp(_ fixture: PathFixture) {
        let original = fixture.path
        let pattern = [7.0, 3, 2, 4]
        let dashes = original.dashed(pattern: pattern, phase: 2.5)
        var expected = 0.0
        let subpaths = original.subpaths
        for k in 0..<subpaths.count { expected += expectedOn(subpaths[k].length(), pattern, phase: 2.5) }
        let got = dashes.length()
        #expect(abs(got - expected) <= 1e-6 * max(expected, 1), "\(got) vs \(expected)")
        for p in ends(dashes) {
            #expect((original.project(p)?.distance ?? .infinity) < 1e-6)
        }
        // No dash is longer than the longest on-length, or two joined at a
        // closed subpath's start.
        for length in lengths(dashes) { #expect(length <= 2 * 7 + 1e-6) }
    }

    /// Dashes found through the arc-length table land where the integrated
    /// length says, in order along each curve.
    @Test
    func arcTableFindsLengthsInOrder() {
        var rng = SplitMix64(seed: 3)
        func point() -> Point { Point(Double.random(in: 0...100, using: &rng), Double.random(in: 0...100, using: &rng)) }
        for _ in 0..<500 {
            let curve = BezierCurve(from: point(), control1: point(), control2: point(), to: point())
            var table = ArcTable(curve)
            let exact = SpeedPolynomial(curve)
            #expect(abs(table.total - exact.length(0, 1, tolerance: 1e-13)) <= 1e-6)
            var previous = 0.0
            for k in 1..<10 {
                let target = table.total * Double(k) / 10
                let t = table.parameter(atLength: target)
                #expect(t >= previous)
                #expect(abs(exact.length(0, t, tolerance: 1e-13) - target) <= 1e-5)
                previous = t
            }
        }
    }

    /// A looser accuracy keeps the pattern within it, relative to each
    /// curve's control polygon.
    @Test(arguments: [1e-5, 1e-3])
    func dashAccuracyBoundsTheError(_ accuracy: Double) {
        var path = BezierPath()
        path.move(to: Point(0, 0))
        path.curve(to: Point(300, 40), control1: Point(80, 160), control2: Point(200, -120))
        path.curve(to: Point(500, 200), control1: Point(380, 150), control2: Point(450, 0))
        let exact = lengths(path.dashed(pattern: [12, 6, 2, 6], phase: 3))
        let loose = lengths(path.dashed(pattern: [12, 6, 2, 6], phase: 3, accuracy: accuracy))
        #expect(exact.count == loose.count)
        // Each curve's control polygon is under 600 long.
        for (a, b) in zip(exact, loose) { #expect(abs(a - b) <= accuracy * 600 * 2) }
    }

    @Test
    func dashMatchesCoreGraphics() {
        let star = path(Shapes.star(cx: 100, cy: 100, r: 80, points: 5, step: 2))
        let ours = star.dashed(pattern: [12, 6], phase: 3)
        let cg = star.cgPath.copy(dashingWithPhase: 3, lengths: [12, 6])
        let theirs = BezierPath(cg)
        #expect(abs(ours.length() - theirs.length()) < 1e-6)
        // CoreGraphics leaves the dash over a closed subpath's start in two.
        let (mine, reference) = (ours.subpaths.count, theirs.subpaths.count)
        #expect(mine == reference || mine == reference - 1)
    }

    // MARK: Widths

    @Test
    func widthProfileInterpolatesWithoutOvershoot() {
        let profile = WidthProfile([.init(position: 0, width: 2), .init(position: 0.3, width: 10), .init(position: 0.6, width: 9), .init(position: 1, width: 0)])
        for stop in profile.stops { #expect(abs(profile.width(at: stop.position) - stop.width) < 1e-12) }
        for k in 0..<(profile.stops.count - 1) {
            let (a, b) = (profile.stops[k], profile.stops[k + 1])
            for s in 0...20 {
                let w = profile.width(at: a.position + (b.position - a.position) * Double(s) / 20)
                #expect(w >= min(a.width, b.width) - 1e-12 && w <= max(a.width, b.width) + 1e-12)
            }
        }
    }

    @Test
    func constantWidthMatchesAStroke() {
        let curve = path("M 10 10 C 60 -40 120 140 190 40 L 150 150")
        let variable = curve.stroked(widths: .constant(12), lineCap: .round, accuracy: 0.01)
        let constant = curve.stroked(width: 12, lineCap: .round, lineJoin: .round, accuracy: 0.01)
        #expect(abs(area(variable) - area(constant)) < 1e-3 * abs(area(constant)), "\(area(variable)) vs \(area(constant))")
        var rng = SplitMix64(seed: 4)
        for _ in 0..<400 {
            let p = Point(x: Double.random(in: 0...200, using: &rng), y: Double.random(in: -20...160, using: &rng))
            let d = curve.project(p)?.distance ?? .infinity
            guard abs(d - 6) > 0.05 else { continue }
            #expect(variable.contains(p) == (d < 6), "\(p) at \(d)")
        }
    }

    @Test
    func taperedLine() {
        let line = path("M 0 0 L 200 0")
        let profile = WidthProfile.tapered(middle: 20)
        let stroke = line.stroked(widths: profile, accuracy: 0.01)
        #expect(abs(abs(area(stroke)) - 2000) < 2, "\(abs(area(stroke)))")
        var rng = SplitMix64(seed: 6)
        for _ in 0..<400 {
            let p = Point(x: Double.random(in: 1...199, using: &rng), y: Double.random(in: -12...12, using: &rng))
            let half = profile.width(at: p.x / 200) / 2
            guard abs(abs(p.y) - half) > 0.05 else { continue }
            #expect(stroke.contains(p) == (abs(p.y) < half), "\(p) half-width \(half)")
        }
    }

    @Test
    func closedWidthIsARing() {
        let circle = path(Shapes.circle(cx: 100, cy: 100, r: 50))
        let ring = circle.stroked(widths: .constant(10))
        #expect(abs(abs(area(ring)) - Double.pi * 1000) < 1, "\(abs(area(ring)))")
        let centre = ring.contains(Point(x: 100, y: 100))
        let band = ring.contains(Point(x: 150, y: 100))
        #expect(!centre && band)
    }

    @Test
    func gallery() {
        var svg = SVGDocument("decorate")
        svg.note("Rounded corners (green), dashes (orange), a tapered brush stroke (blue).")
        let star = path(Shapes.star(cx: 90, cy: 90, r: 70, points: 5, step: 2))
        svg.path(star, style: SVGDocument.Style(stroke: "#9ca3af", fill: nil, strokeWidth: 1), anatomy: false)
        svg.path(path("M 30 30 L 150 30 L 150 150 L 30 150 Z M 50 50 L 130 60 L 90 130 Z").roundedCorners(radius: 14), style: SVGDocument.Style(stroke: "#15803d", fill: "#22c55e", fillOpacity: 0.3, strokeWidth: 2), anatomy: false)
        svg.path(star.dashed(pattern: [14, 6, 2, 6]), style: SVGDocument.Style(stroke: "#d97706", fill: nil, strokeWidth: 3), anatomy: false)
        let brush = path("M 200 40 C 260 -20 320 120 380 60 C 440 0 420 160 300 170 C 240 175 220 120 250 110")
        svg.path(brush.stroked(widths: WidthProfile([.init(position: 0, width: 0), .init(position: 0.2, width: 24), .init(position: 0.7, width: 8), .init(position: 1, width: 0)])), style: SVGDocument.Style(stroke: "#1d4ed8", fill: "#3b82f6", fillOpacity: 0.5, strokeWidth: 1), anatomy: false)
        SVGOutput.write(svg, to: "decorate/gallery")
    }
}
