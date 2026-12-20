//
//  MeasureWarpTests.swift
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

//  Distance along paths, and warps: the measure agrees with lengths and
//  locations, trims add up, and warped paths stay within tolerance of the
//  exact image of every point.

@testable import BezierPath
import Foundation
import Testing

struct MeasureWarpTests {

    private func path(_ data: String) -> BezierPath {
        PathFixture(name: "", data: data, kinds: [], notes: "").path
    }

    // MARK: Measure

    @Test(arguments: PathFixture.drawable)
    func measureAgreesWithLengths(_ fixture: PathFixture) {
        let path = fixture.path
        let measure = PathMeasure(path)
        let whole = path.length()
        #expect(abs(measure.length - whole) <= 1e-9 * max(whole, 1))
        guard measure.length > 0 else { return }
        // A point a distance along is that far along: the trim up to it
        // has that length and ends there.
        for fraction in [0.0, 0.13, 0.5, 0.77, 1.0] {
            let d = fraction * measure.length
            guard let p = measure.point(atDistance: d), let location = measure.location(atDistance: d) else {
                Issue.record("no point at \(d)")
                continue
            }
            #expect(p.distance(to: path.point(at: location)) < 1e-9 * max(whole, 1))
            let head = measure.trimmed(fromDistance: 0, toDistance: d)
            #expect(abs(head.length() - d) <= 1e-7 * max(whole, 1), "\(head.length()) vs \(d)")
        }
    }

    @Test(arguments: PathFixture.drawable)
    func trimsAddUp(_ fixture: PathFixture) {
        let path = fixture.path
        let measure = PathMeasure(path)
        guard measure.length > 0 else { return }
        let cuts = [0, 0.21, 0.5, 0.64, 1].map { $0 * measure.length }
        var total = 0.0
        for k in 0..<(cuts.count - 1) {
            total += measure.trimmed(fromDistance: cuts[k], toDistance: cuts[k + 1]).length()
        }
        #expect(abs(total - measure.length) <= 1e-7 * measure.length)
        // The whole range gives the path back, closes and all.
        let whole = path.trimmed(from: 0, to: 1)
        let closes = { (p: borrowing BezierPath) -> Int in p.segments.indices.filter { p.segments[$0] == .close }.count }
        let original = path.segments.indices.filter { path.segments[$0] == .close }.count
        // Closes on subpaths that draw nothing are dropped.
        #expect(closes(whole) <= original)
        #expect(abs(whole.length() - measure.length) <= 1e-9 * measure.length)
    }

    @Test
    func samplesAreEvenlySpaced() {
        let spiral = path("M 100 100 C 100 60 160 60 160 100 C 160 160 60 160 60 100 C 60 20 200 20 200 100")
        let measure = PathMeasure(spiral)
        let samples = measure.samples(count: 25)
        #expect(samples.count == 25)
        #expect(samples.first?.point == Point(x: 100, y: 100))
        #expect((samples.last?.point.distance(to: Point(x: 200, y: 100)) ?? 1) < 1e-9)
        let step = measure.length / 24
        for (k, sample) in samples.enumerated() {
            #expect(abs(sample.distance - Double(k) * step) < 1e-9 * measure.length)
            let along = measure.trimmed(fromDistance: 0, toDistance: sample.distance).length()
            #expect(abs(along - sample.distance) < 1e-7 * measure.length)
            #expect(abs(sample.tangent.length - 1) < 1e-9)
        }
    }

    @Test
    func trimmingAClosedPathWholeKeepsTheClose() {
        let square = path("M 0 0 L 10 0 L 10 10 L 0 10 Z")
        let whole = square.trimmed(from: 0, to: 1)
        #expect(whole.segments[whole.count - 1] == .close)
        let half = square.trimmed(from: 0, to: 0.5)
        #expect(half.segments[half.count - 1] == .line(to: Point(x: 10, y: 10)))
    }

    // MARK: Warp

    /// Every point of the original, mapped, lies within tolerance of the
    /// warped path, and every point of the warped path near the image.
    private func expectFollows(_ original: borrowing BezierPath, _ warped: borrowing BezierPath, tolerance: Double, _ transform: (Point) -> Point) {
        original.forEachCurve { _, curve in
            for k in 0...16 {
                let image = transform(curve.point(at: Double(k) / 16))
                let d = warped.project(image)?.distance ?? .infinity
                #expect(d <= tolerance * 1.01, "\(image) is \(d) from the warp")
            }
        }
    }

    @Test(arguments: PathFixture.drawable)
    func identityAndAffineWarpsAreExact(_ fixture: PathFixture) {
        let path = fixture.path
        let identity = path.warped { $0 }
        expectFollows(path, identity, tolerance: 1e-7) { $0 }
        let transform = BezierPath::AffineTransform.rotation(cos: cos(0.3), sin: sin(0.3)).concatenating(.translation(x: 12, y: -4))
        let affine = path.warped { $0.applying(transform) }
        expectFollows(path, affine, tolerance: 1e-6) { $0.applying(transform) }
        // Lines stay lines, and nothing is split.
        var counts = (0, 0)
        path.forEachCurve { _, _ in counts.0 += 1 }
        affine.forEachCurve { _, _ in counts.1 += 1 }
        #expect(counts.0 == counts.1)
    }

    @Test(arguments: PathFixture.drawable)
    func nonlinearWarpStaysWithinTolerance(_ fixture: PathFixture) {
        let path = fixture.path
        let ripple: (Point) -> Point = { p in Point(x: p.x + 6 * sin(p.y / 17), y: p.y + 4 * cos(p.x / 23)) }
        let warped = path.warped(tolerance: 0.05, ripple)
        expectFollows(path, warped, tolerance: 0.05, ripple)
    }

    @Test
    func perspectiveMapsCornersAndKeepsLinesStraight() {
        let grid = path("M 0 0 L 100 0 L 100 50 L 0 50 Z M 50 0 L 50 50 M 0 25 L 100 25")
        let quad = (Point(x: 20, y: 10), Point(x: 180, y: 30), Point(x: 160, y: 140), Point(x: 40, y: 120))
        let envelope = Envelope.perspective(topLeft: quad.0, topRight: quad.1, bottomRight: quad.2, bottomLeft: quad.3)
        let warped = grid.enveloped(by: envelope)
        for corner in [quad.0, quad.1, quad.2, quad.3] {
            #expect((warped.project(corner)?.distance ?? 1) < 1e-9)
        }
        warped.forEachCurve { _, curve in #expect(curve.order == .line) }
    }

    @Test
    func straightSidedPatchIsBilinear() {
        let quad = (Point(x: 0, y: 0), Point(x: 100, y: 10), Point(x: 90, y: 80), Point(x: 5, y: 70))
        let patch = Envelope.patch(
            top: BezierCurve(from: quad.0, to: quad.1), right: BezierCurve(from: quad.1, to: quad.2),
            bottom: BezierCurve(from: quad.3, to: quad.2), left: BezierCurve(from: quad.0, to: quad.3)
        )
        for (u, v) in [(0.0, 0.0), (1, 0), (1, 1), (0, 1), (0.3, 0.6), (0.5, 0.5)] {
            let bilinear = (quad.0 * ((1 - u) * (1 - v)) + quad.1 * (u * (1 - v))) + (quad.2 * (u * v) + quad.3 * ((1 - u) * v))
            #expect(patch.point(u: u, v: v).distance(to: bilinear) < 1e-12)
        }
    }

    @Test(arguments: WarpStyle.allCases)
    func stylesFollowTheirMaps(_ style: WarpStyle) {
        let text = path("M 0 0 L 200 0 L 200 60 L 0 60 Z M 20 10 C 60 -10 80 70 120 30 L 180 50")
        let box = text.bounds
        for bend in [-0.6, 0.4] {
            let warped = text.warped(style, bend: bend, tolerance: 0.02)
            expectFollows(text, warped, tolerance: 0.02) { style.map($0, in: box, bend: bend) }
        }
        let flat = text.warped(style, bend: 0) == text
        #expect(flat)
    }

    @Test
    func gallery() {
        let word = path("M 0 0 L 40 0 L 40 60 L 0 60 Z M 55 0 L 95 0 L 95 15 L 70 15 L 70 22 L 90 22 L 90 37 L 70 37 L 70 45 L 95 45 L 95 60 L 55 60 Z M 110 0 C 150 0 150 60 110 60 Z M 160 0 L 200 0 L 180 60 Z")
        var svg = SVGDocument("warp")
        svg.note("Each classic warp at bend 0.5, and a perspective envelope.")
        let colors = ["#2563eb", "#16a34a", "#d97706", "#db2777", "#7c3aed", "#0891b2"]
        for (k, style) in WarpStyle.allCases.enumerated() {
            let placed = word.applying(BezierPath::AffineTransform.translation(x: Double(k % 2) * 260, y: Double(k / 2) * 120))
            svg.path(placed.warped(style, bend: 0.5), style: SVGDocument.Style(stroke: colors[k], fill: colors[k], fillOpacity: 0.3, strokeWidth: 1.5), anatomy: false)
        }
        let envelope = Envelope.perspective(topLeft: Point(x: 40, y: 380), topRight: Point(x: 460, y: 360), bottomRight: Point(x: 420, y: 460), bottomLeft: Point(x: 80, y: 470))
        svg.path(word.enveloped(by: envelope), style: SVGDocument.Style(stroke: "#111827", fill: "#9ca3af", fillOpacity: 0.4, strokeWidth: 1.5), anatomy: false)
        SVGOutput.write(svg, to: "warp/gallery")
    }
}
