//
//  FitTests.swift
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

//  Curve fitting and smoothing: fitted curves stay within tolerance of
//  every point and join smoothly; Catmull–Rom passes through every point
//  smoothly; monotone curves pass through every point without overshoot.

@testable import BezierPath
import Foundation
import Testing

struct FitTests {

    /// Samples of a smooth closed shape, a spiral and a noisy stroke.
    static let samples: [(name: String, points: [Point], closed: Bool)] = {
        var rng = SplitMix64(seed: 3)
        let circle = (0..<120).map { k -> Point in
            let a = Double(k) / 120 * 2 * .pi
            return Point(x: 100 + 70 * cosine(a), y: 100 + 50 * sine(a))
        }
        let spiral = (0..<400).map { k -> Point in
            let a = Double(k) * 0.05
            return Point(x: 100 + 3 * a * cosine(a), y: 100 + 3 * a * sine(a))
        }
        let stroke = (0..<300).map { k -> Point in
            let x = Double(k)
            return Point(x: x, y: 40 * sine(x / 30) + Double.random(in: -0.4...0.4, using: &rng))
        }
        let zigzag = (0..<40).map { k in Point(x: Double(k) * 10, y: k.isMultiple(of: 2) ? 0 : 30) }
        return [("ellipse", circle, true), ("spiral", spiral, false), ("stroke", stroke, false), ("zigzag", zigzag, false)]
    }()

    @Test(arguments: [0.1, 1.0, 4.0])
    func fitStaysWithinTolerance(_ tolerance: Double) {
        for sample in Self.samples {
            let fitted = BezierPath.fitting(sample.points, tolerance: tolerance, closed: sample.closed)
            var curves = 0
            fitted.forEachCurve { _, _ in curves += 1 }
            for p in sample.points {
                let d = fitted.project(p)?.distance ?? .infinity
                #expect(d <= tolerance * (1 + 1e-9), "\(sample.name): \(p) is \(d) away")
            }
            #expect(curves < sample.points.count, "\(sample.name): \(curves) curves")
            let segments = fitted.segments
            #expect(segments.indices.contains { segments[$0] == .close } == sample.closed)
        }
    }

    @Test
    func fitJoinsSmoothly() {
        for sample in Self.samples where sample.name != "zigzag" {
            let fitted = BezierPath.fitting(sample.points, tolerance: 0.5, closed: sample.closed)
            var curves: [BezierCurve] = []
            fitted.forEachCurve { _, curve in curves.append(curve) }
            for k in 1..<curves.count where curves[k].order == .cubic && curves[k - 1].order == .cubic {
                let a = curves[k - 1].tangent(at: 1)
                let b = curves[k].tangent(at: 0)
                #expect(a.dot(b) > 1 - 1e-9, "\(sample.name): corner at \(curves[k].from)")
            }
        }
    }

    @Test
    func fitOfACubicIsOneCurve() {
        let curve = BezierCurve(from: Point(x: 0, y: 0), control1: Point(x: 30, y: 90), control2: Point(x: 120, y: 100), to: Point(x: 150, y: 10))
        let points = (0...60).map { curve.point(at: Double($0) / 60) }
        let fitted = BezierPath.fitting(points, tolerance: 1)
        var count = 0
        fitted.forEachCurve { _, _ in count += 1 }
        #expect(count == 1)
    }

    @Test
    func cornersAreKept() {
        let square = [Point(x: 0, y: 0), Point(x: 50, y: 0), Point(x: 100, y: 0), Point(x: 100, y: 50), Point(x: 100, y: 100), Point(x: 50, y: 100), Point(x: 0, y: 100), Point(x: 0, y: 50)]
        let fitted = BezierPath.fitting(square, tolerance: 0.5, closed: true, cornerAngle: .pi / 4)
        for corner in [Point(x: 0, y: 0), Point(x: 100, y: 0), Point(x: 100, y: 100), Point(x: 0, y: 100)] {
            #expect((fitted.project(corner)?.distance ?? 1) < 1e-9)
        }
        // Without corners the fit rounds them off within tolerance.
        let rounded = BezierPath.fitting(square, tolerance: 0.5, closed: true)
        for p in square { #expect((rounded.project(p)?.distance ?? 1) <= 0.5 + 1e-9) }
    }

    @Test
    func fittedPathFollowsSubpaths() {
        let path = PathFixture(name: "", data: "M 0 0 L 10 2 L 20 3 L 30 2 L 40 0 M 0 50 L 30 50 L 30 80 Z", kinds: [], notes: "").path
        let fitted = path.fitted(tolerance: 0.5)
        #expect(fitted.subpaths.count == 2)
        let segments = fitted.segments
        #expect(segments.indices.contains { segments[$0] == .close })
    }

    @Test(arguments: [BezierPath.CatmullRomParameterization.uniform, .centripetal, .chordal])
    func catmullRomInterpolatesSmoothly(_ parameterization: BezierPath.CatmullRomParameterization) {
        for sample in Self.samples {
            let points = Array(sample.points.enumerated().filter { $0.offset.isMultiple(of: 7) }.map(\.element))
            let spline = BezierPath.catmullRom(through: points, closed: sample.closed, parameterization: parameterization)
            var curves: [BezierCurve] = []
            spline.forEachCurve { _, curve in curves.append(curve) }
            #expect(curves.count == (sample.closed ? points.count : points.count - 1))
            for (k, curve) in curves.enumerated() {
                #expect(curve.from == points[k])
                #expect(curve.to == points[(k + 1) % points.count])
                if k > 0 || sample.closed {
                    let previous = curves[(k + curves.count - 1) % curves.count]
                    let a = previous.control2 - previous.to
                    let b = curve.control1 - curve.from
                    // Handles opposite each other: tangent continuity.
                    #expect(abs(a.cross(b)) <= 1e-9 * (a.length * b.length + 1e-300) && a.dot(b) <= 0, "\(sample.name) at \(k)")
                }
            }
        }
    }

    @Test
    func centripetalHasNoLoops() {
        // Unevenly spaced points that make the uniform spline loop.
        let points = [Point(x: 0, y: 0), Point(x: 10, y: 40), Point(x: 12, y: 41), Point(x: 60, y: 0)]
        let spline = BezierPath.catmullRom(through: points, parameterization: .centripetal)
        #expect(spline.selfIntersections().isEmpty)
    }

    @Test
    func monotoneDoesNotOvershoot() {
        var rng = SplitMix64(seed: 8)
        var x = 0.0
        var points: [Point] = []
        for k in 0..<200 {
            x += Double.random(in: 0.5...20, using: &rng)
            // Runs of rises, falls and flats.
            let y = k % 30 < 10 ? Double(k) : k % 30 < 20 ? 40 - Double(k % 10) * 3 : 7
            points.append(Point(x: x, y: y + (k % 30 < 20 ? Double.random(in: 0...0.5, using: &rng) : 0)))
        }
        let graph = BezierPath.monotone(through: points)
        var curves: [BezierCurve] = []
        graph.forEachCurve { _, curve in curves.append(curve) }
        #expect(curves.count == points.count - 1)
        for (k, curve) in curves.enumerated() {
            #expect(curve.from == points[k] && curve.to == points[k + 1])
            let lo = min(points[k].y, points[k + 1].y)
            let hi = max(points[k].y, points[k + 1].y)
            var previousX = -Double.infinity
            for s in 0...20 {
                let p = curve.point(at: Double(s) / 20)
                #expect(p.y >= lo - 1e-9 && p.y <= hi + 1e-9, "segment \(k) overshoots: \(p.y) outside \(lo)...\(hi)")
                #expect(p.x >= previousX, "segment \(k) turns back in x")
                previousX = p.x
            }
        }
        // Smooth where it curves: matching slopes either side of each point.
        for k in 1..<curves.count {
            let a = curves[k - 1].to - curves[k - 1].control2
            let b = curves[k].control1 - curves[k].from
            #expect(abs(a.y / a.x - b.y / b.x) <= 1e-9 * max(1, abs(a.y / a.x)))
        }
    }

    @Test
    func gallery() {
        var svg = SVGDocument("fit · smooth")
        svg.note("Grey: input points. Green: Schneider fit, tolerance 1. Blue: centripetal Catmull–Rom through every 7th point.")
        for sample in Self.samples where sample.name != "zigzag" {
            var polyline = BezierPath()
            for (k, p) in sample.points.enumerated() { if k == 0 { polyline.move(to: p) } else { polyline.line(to: p) } }
            svg.path(polyline, style: SVGDocument.Style(stroke: "#9ca3af", fill: nil, strokeWidth: 1), anatomy: false)
            svg.path(BezierPath.fitting(sample.points, tolerance: 1, closed: sample.closed), style: SVGDocument.Style(stroke: "#15803d", fill: nil, strokeWidth: 2), anatomy: true)
            let sparse = Array(sample.points.enumerated().filter { $0.offset.isMultiple(of: 7) }.map(\.element))
            svg.path(BezierPath.catmullRom(through: sparse, closed: sample.closed), style: SVGDocument.Style(stroke: "#2563eb", fill: nil, strokeWidth: 1, dashed: true), anatomy: false)
        }
        SVGOutput.write(svg, to: "fit/smooth")
    }
}

private func sine(_ x: Double) -> Double { sin(x) }
private func cosine(_ x: Double) -> Double { cos(x) }
